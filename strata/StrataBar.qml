// Strata Monitor - bar widget + popout panel
// Reads the status published by the daemon via a global var: a compact pill
// for the bar and a landscape dashboard popout (hero, ring gauges, metric
// tiles, decode-speed sparkline) sized to fit without scrolling. Read-only.
import QtQuick
import qs.Common
import qs.Services
import qs.Widgets
import qs.DCommon.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    property var popoutService: null

    // Pill only while the daemon reports the server reachable (marker file
    // maintained by the daemon on health transitions; no network in the check).
    visibilityCommand: "test -f $HOME/.cache/strata-monitor-online"
    visibilityInterval: 30

    popoutWidth: 960
    popoutHeight: 560

    PluginGlobalVar {
        id: statusVar
        varName: "strataStatus"
        defaultValue: "{}"
    }

    readonly property var payload: {
        try { return JSON.parse(statusVar.value || "{}") } catch (e) { return {} }
    }
    readonly property var st: payload.status || {}
    readonly property var act: st.activity || {}
    readonly property var timings: st.last_timings || {}
    readonly property var gpu: (st.machine || {}).gpu || null
    readonly property var ram: (st.machine || {}).ram || null
    readonly property bool online: payload.ok === true
    readonly property bool needsKey: payload.needsKey === true
    readonly property var history: payload.history || []
    readonly property var historyValues: root.history.map(h => h.v)
    // Prefill t/s per poll, aligned with historyValues (null -> 0 so the two
    // series stay index-aligned for the dual sparkline).
    readonly property var prefillHistoryValues: root.history.map(h => {
        const s = h.s
        return typeof s === "number" ? s : 0
    })
    readonly property int historyLength: 90
    // Host telemetry from the /metrics endpoint (null when no key or fetch failed).
    readonly property var hw: payload.hardware || {}
    readonly property var hwStatic: payload.metrics_static || {}
    // Per-poll host I/O samples for the Host I/O chart.
    readonly property var hwHistory: payload.hwHistory || []
    readonly property var hwHistoryValues: {
        const pick = k => root.hwHistory.map(h => typeof h[k] === "number" ? h[k] : 0)
        return { pcieRx: pick("pcieRx"), pcieTx: pick("pcieTx"), diskRd: pick("diskRd"), diskWr: pick("diskWr") }
    }

    // ---- value palette (classical indicator colors) ----
    // Resource gauges color by utilization level, not by metric identity:
    // green under 70%, amber at/above 70% and below 90%, red at/above 90%.
    readonly property var palette: ({
        gaugeGood: Theme.success,
        gaugeWarn: Theme.warning,
        gaugeBad: Theme.error,
        decode: Theme.primary,
        prefill: Theme.secondary,
        pcie: Theme.primary,
        disk: Theme.secondary
    })

    // Gauge color for a utilization ratio (0..1); neutral when no data.
    function gaugeColor(ratio) {
        if (ratio < 0) return Theme.surfaceVariantText
        if (ratio >= 0.9) return palette.gaugeBad
        if (ratio >= 0.7) return palette.gaugeWarn
        return palette.gaugeGood
    }

    // Prefill speed for the hero; empty string when unknown.
    function prefillValue() {
        const t = root.timings
        if (typeof t.prompt_n !== "number" || typeof t.prompt_ms !== "number" || t.prompt_n < 2 || t.prompt_ms <= 0)
            return ""
        return (t.prompt_n / (t.prompt_ms / 1000)).toFixed(0)
    }

    // Combined disk rd/wr rate for the stats column.
    function diskRate() {
        const h = root.hw
        if (!h || typeof h.disk_read_mb !== "number" || typeof h.disk_write_mb !== "number")
            return "—"
        return h.disk_read_mb.toFixed(1) + " / " + h.disk_write_mb.toFixed(1) + " MB/s"
    }

    // ---- formatting helpers ----

    function fmtDuration(sec) {
        if (typeof sec !== "number" || sec < 0)
            return "—"
        const d = Math.floor(sec / 86400)
        const h = Math.floor((sec % 86400) / 3600)
        const m = Math.floor((sec % 3600) / 60)
        if (d > 0)
            return d + "d " + h + "h"
        if (h > 0)
            return h + "h " + m + "m"
        return m + "m"
    }

    // Compact token counts: 131072 -> "128k".
    function fmtTokens(n) {
        if (typeof n !== "number" || n <= 0)
            return "—"
        if (n >= 1000)
            return (n / 1000).toFixed(n >= 10000 ? 0 : 1) + "k"
        return String(n)
    }

    // Tokens per second from a finished request's engine timings.
    function fmtSpeed(n, ms) {
        if (typeof n !== "number" || typeof ms !== "number" || n < 2 || ms <= 0)
            return "—"
        return (n / (ms / 1000)).toFixed(1) + " t/s"
    }

    // Numeric decode speed for the hero block; empty string when unknown.
    function speedValue(n, ms) {
        if (typeof n !== "number" || typeof ms !== "number" || n < 2 || ms <= 0)
            return ""
        return (n / (ms / 1000)).toFixed(1)
    }

    function fmtTime(ts) {
        if (typeof ts !== "number" || ts <= 0)
            return "—"
        return new Date(ts * 1000).toLocaleTimeString(Qt.locale(), "HH:mm:ss")
    }

    // Speculative-decoding acceptance, "90%" or "" when no draft ran.
    readonly property string draftAccept: {
        const t = root.timings
        if (typeof t.draft_n !== "number" || t.draft_n <= 0)
            return ""
        return Math.round((t.draft_n_accepted || 0) / t.draft_n * 100) + "%"
    }

    // Pill label: in-flight count while busy, else the last request's decode
    // speed; empty when there is nothing to say.
    readonly property string pillLabel: {
        if (!root.online)
            return ""
        const inflight = root.act.in_flight || 0
        if (inflight > 0)
            return String(inflight)
        return root.fmtSpeed(root.timings.predicted_n, root.timings.predicted_ms) === "—" ? ""
            : root.fmtSpeed(root.timings.predicted_n, root.timings.predicted_ms)
    }

    // MB/s rate from /metrics hardware telemetry.
    function fmtRate(mbPerSec) {
        if (typeof mbPerSec !== "number" || mbPerSec < 0)
            return "—"
        return mbPerSec.toFixed(mbPerSec >= 100 ? 0 : 1) + " MB/s"
    }

    // PCIe link, e.g. "Gen3 x8"; "—" when metrics are unavailable.
    readonly property string pcieLink: {
        const h = root.hw
        if (!h || typeof h.gpu_pcie_gen !== "number" || typeof h.gpu_pcie_width !== "number")
            return "—"
        return "Gen" + h.gpu_pcie_gen + " x" + h.gpu_pcie_width
    }

    readonly property int pillIconSize: Math.round((Theme.iconSize ? Theme.iconSize : 16) * 0.8)

    component PillRow: Item {
        implicitWidth: pillRow.implicitWidth
        implicitHeight: pillRow.implicitHeight

        Row {
            id: pillRow
            spacing: 6

            DIcon {
                anchors.verticalCenter: parent.verticalCenter
                name: "memory"
                size: root.pillIconSize
                color: Theme.surfaceVariantText
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.pillLabel.length > 0
                text: root.pillLabel
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
            }
        }
    }

    horizontalBarPill: Component { PillRow {} }
    verticalBarPill: Component { PillRow {} }

    // ---- reusable bits ----

    // Label/value line. Column/Row lay out by implicit size, so bind both.
    component StatRow: Item {
        property string label: ""
        property string value: ""
        width: parent.width
        implicitWidth: width
        implicitHeight: 22
        height: 22

        StyledText {
            id: statLabel
            anchors.left: parent.left
            anchors.right: statValue.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            text: label
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceVariantText
            elide: Text.ElideRight
        }

        StyledText {
            id: statValue
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: value
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceText
            maximumLineCount: 1
            elide: Text.ElideMiddle
        }
    }

    component Card: StyledRect {
        id: card
        property string title: ""
        property string icon: ""
        default property alias cardBody: cardCol.children
        readonly property int bodyHeight: cardCol.height + Theme.spacingM * 2
        width: parent.width
        implicitWidth: parent.width
        implicitHeight: bodyHeight
        height: bodyHeight
        color: Theme.surfaceContainerHigh
        radius: Theme.cornerRadius

        Column {
            id: cardCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.spacingM
            spacing: 8

            Row {
                spacing: Theme.spacingS

                DIcon {
                    visible: card.icon !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    name: card.icon
                    size: Theme.fontSizeMedium
                    color: Theme.surfaceVariantText
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: card.title.toUpperCase()
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.DemiBold
                    color: Theme.surfaceVariantText
                }
            }
        }
    }

    // One ring gauge + caption + detail line; sized by the row it sits in.
    component GaugeCell: Item {
        id: cellRoot
        property string caption: ""
        property string detail: ""
        property real ratio: -1 // negative = no data (empty ring)
        property color ringColor: Theme.primary
        property int cellCount: 3
        readonly property real cellWidth: (parent.width - Theme.spacingM * (cellCount - 1)) / cellCount
        implicitWidth: cellWidth
        implicitHeight: cellCol.height
        width: cellWidth
        height: cellCol.height

        Column {
            id: cellCol
            // Fixed width: the detail line binds parent.width, so letting the
            // column size from its children would be a binding loop.
            width: parent.width
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.spacingS

            DRingGauge {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 56
                height: 56
                value: cellRoot.ratio
                strokeWidth: 7
                ringColor: cellRoot.ringColor

                StyledText {
                    anchors.centerIn: parent
                    text: cellRoot.ratio >= 0 ? Math.round(cellRoot.ratio * 100) + "%" : "—"
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }
            }

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: cellRoot.caption
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.Medium
                color: Theme.surfaceText
            }

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                text: cellRoot.detail
                font.pixelSize: Theme.fontSizeXSmall
                color: Theme.surfaceVariantText
                maximumLineCount: 1
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }

    // Metric tile: big value + small label, for the session grid.
    // Small status chip: colored dot + label (loaded / unloaded / offline).
    component StateChip: Item {
        property string label: ""
        property color fg: Theme.surfaceVariantText
        implicitWidth: chipRow.implicitWidth + Theme.spacingS * 2
        implicitHeight: 22
        width: implicitWidth
        height: 22

        StyledRect {
            anchors.fill: parent
            radius: height / 2
            color: Theme.surfaceContainerHighest
        }

        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 5

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 7
                height: 7
                radius: 3.5
                color: parent.parent.fg
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: parent.parent.label
                font.pixelSize: Theme.fontSizeXSmall
                font.weight: Font.DemiBold
                color: parent.parent.fg
            }
        }
    }

    // Legend line for the Host I/O chart: color swatch + label + value.
    component LegendRow: Item {
        property color color: Theme.surfaceVariantText
        property string label: ""
        property string value: ""
        implicitHeight: 18
        height: 18

        Row {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 8
                height: 8
                radius: 2
                color: parent.parent.color
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: parent.parent.label
                font.pixelSize: Theme.fontSizeXSmall
                color: Theme.surfaceVariantText
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: parent.parent.value
                font.pixelSize: Theme.fontSizeXSmall
                font.weight: Font.Medium
                color: Theme.surfaceText
            }
        }
    }

    // ---- popout panel (landscape dashboard, fixed height, no scrolling) ----

    popoutContent: Component {
        PopoutComponent {
            id: popRoot
            headerText: ""
            detailsText: ""

            // Tell the daemon to refresh faster while the panel is shown.
            readonly property bool panelShown: parentPopout ? parentPopout.shouldBeVisible === true : false
            onPanelShownChanged: PluginService.setGlobalVar(root.pluginId, "strataPanelOpen", panelShown)
            Component.onDestruction: PluginService.setGlobalVar(root.pluginId, "strataPanelOpen", false)

            Column {
                id: innerCol
                width: parent.width
                spacing: Theme.spacingM

                // ---- API key warning ----
                StyledRect {
                    visible: root.needsKey
                    width: parent.width
                    implicitHeight: keyCol.height + Theme.spacingM * 2
                    height: implicitHeight
                    radius: Theme.cornerRadius
                    color: Theme.surfaceContainerHigh

                    Column {
                        id: keyCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Theme.spacingM
                        spacing: 4

                        Row {
                            spacing: Theme.spacingS

                            DIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "key"
                                size: Theme.fontSizeMedium
                                color: Theme.error
                            }

                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "API KEY REQUIRED"
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Font.DemiBold
                                color: Theme.error
                            }
                        }

                        StyledText {
                            text: "The server answered 401. Store its API key in the keyring or point the plugin at a key file (plugin settings). Only the basic status is shown until then."
                            width: parent.width
                            wrapMode: Text.WordWrap
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }
                    }
                }

                // ---- hero: identity left, headline numbers right ----
                StyledRect {
                    width: parent.width
                    implicitHeight: 96
                    height: 96
                    radius: Theme.cornerRadius
                    color: Theme.surfaceContainerHigh

                    Column {
                        id: heroLeft
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spacingL
                        anchors.right: heroNumbers.left
                        anchors.rightMargin: Theme.spacingL
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spacingS

                        StyledText {
                            text: "STRATA SERVER"
                            font.pixelSize: Theme.fontSizeXSmall
                            font.weight: Font.DemiBold
                            color: Theme.surfaceVariantText
                        }

                        StyledText {
                            width: parent.width
                            text: root.online ? (root.st.model || "No model") : "Unreachable"
                            font.pixelSize: Theme.fontSizeLarge
                            font.weight: Font.Bold
                            color: Theme.surfaceText
                            maximumLineCount: 1
                            elide: Text.ElideMiddle
                        }

                        Row {
                            spacing: Theme.spacingS

                            StateChip {
                                visible: root.online
                                label: !root.online ? "OFFLINE"
                                    : (root.st.loaded === true ? "LOADED" : "UNLOADED")
                                fg: !root.online ? Theme.error
                                    : (root.st.loaded === true ? Theme.success : Theme.warning)
                            }

                            StyledText {
                                visible: root.online && typeof root.st.uptime_s === "number"
                                anchors.verticalCenter: parent.verticalCenter
                                text: "up " + root.fmtDuration(root.st.uptime_s)
                                font.pixelSize: Theme.fontSizeXSmall
                                color: Theme.surfaceVariantText
                            }

                            StyledText {
                                visible: root.online && typeof (root.st.concurrency || {}).serving === "number"
                                anchors.verticalCenter: parent.verticalCenter
                                text: ((root.st.concurrency || {}).serving) + " serving"
                                font.pixelSize: Theme.fontSizeXSmall
                                color: Theme.surfaceVariantText
                            }
                        }
                    }

                    Row {
                        id: heroNumbers
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spacingL
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spacingXL

                        Column {
                            spacing: 2

                            StyledText {
                                text: root.speedValue(root.timings.predicted_n, root.timings.predicted_ms) || "—"
                                font.pixelSize: Theme.fontSizeXXLarge
                                font.weight: Font.Bold
                                color: root.palette.decode
                                horizontalAlignment: Text.AlignRight
                            }

                            StyledText {
                                text: "tokens/s · decode"
                                font.pixelSize: Theme.fontSizeXSmall
                                color: Theme.surfaceVariantText
                                horizontalAlignment: Text.AlignRight
                            }
                        }

                        Column {
                            spacing: 2

                            StyledText {
                                text: root.prefillValue() || "—"
                                font.pixelSize: Theme.fontSizeXXLarge
                                font.weight: Font.Bold
                                color: root.palette.prefill
                                horizontalAlignment: Text.AlignRight
                            }

                            StyledText {
                                text: "tokens/s · prefill"
                                font.pixelSize: Theme.fontSizeXSmall
                                color: Theme.surfaceVariantText
                                horizontalAlignment: Text.AlignRight
                            }
                        }
                    }
                }

                // ---- resource gauges: one glance at hardware usage ----
                Row {
                    width: parent.width
                    spacing: Theme.spacingM

                    GaugeCell {
                        cellCount: 5
                        caption: "GPU"
                        detail: (root.gpu && root.gpu.name) || "no data"
                        ratio: root.gpu && typeof root.gpu.util_pct === "number"
                            ? root.gpu.util_pct / 100 : -1
                        ringColor: root.gaugeColor(root.gpu && typeof root.gpu.util_pct === "number" ? root.gpu.util_pct / 100 : -1)
                    }

                    GaugeCell {
                        cellCount: 5
                        caption: "VRAM"
                        detail: root.gpu && typeof root.gpu.used_mib === "number"
                            ? (root.gpu.used_mib / 1024).toFixed(1) + " / " + ((root.gpu.total_mib || 0) / 1024).toFixed(1) + " GiB"
                            : "no data"
                        ratio: root.gpu && typeof root.gpu.used_mib === "number" && (root.gpu.total_mib || 0) > 0
                            ? root.gpu.used_mib / root.gpu.total_mib : -1
                        ringColor: root.gaugeColor(root.gpu && typeof root.gpu.used_mib === "number" && (root.gpu.total_mib || 0) > 0 ? root.gpu.used_mib / root.gpu.total_mib : -1)
                    }

                    GaugeCell {
                        cellCount: 5
                        caption: "RAM"
                        detail: root.ram && typeof root.ram.used_gib === "number"
                            ? root.ram.used_gib.toFixed(1) + " / " + (root.ram.total_gib || 0).toFixed(1) + " GiB"
                            : "no data"
                        ratio: root.ram && typeof root.ram.used_gib === "number" && (root.ram.total_gib || 0) > 0
                            ? root.ram.used_gib / root.ram.total_gib : -1
                        ringColor: root.gaugeColor(root.ram && typeof root.ram.used_gib === "number" && (root.ram.total_gib || 0) > 0 ? root.ram.used_gib / root.ram.total_gib : -1)
                    }

                    GaugeCell {
                        cellCount: 5
                        caption: "CPU"
                        detail: typeof root.hw.cpu === "number" ? Math.round(root.hw.cpu) + "% · " + (root.hwStatic.cores || "?") + " cores" : "no data"
                        ratio: typeof root.hw.cpu === "number" ? root.hw.cpu / 100 : -1
                        ringColor: root.gaugeColor(typeof root.hw.cpu === "number" ? root.hw.cpu / 100 : -1)
                    }

                    GaugeCell {
                        cellCount: 5
                        caption: "GPU power"
                        detail: root.gpu && typeof root.gpu.power_w === "number"
                            ? root.gpu.power_w.toFixed(0) + (root.hw && typeof root.hw.gpu_power_limit === "number" ? " / " + root.hw.gpu_power_limit.toFixed(0) : "") + " W"
                            : "no data"
                        ratio: root.gpu && typeof root.gpu.power_w === "number" && root.hw && typeof root.hw.gpu_power_limit === "number" && root.hw.gpu_power_limit > 0
                            ? root.gpu.power_w / root.hw.gpu_power_limit : -1
                        ringColor: root.gaugeColor(root.gpu && typeof root.gpu.power_w === "number" && root.hw && typeof root.hw.gpu_power_limit === "number" && root.hw.gpu_power_limit > 0 ? root.gpu.power_w / root.hw.gpu_power_limit : -1)
                    }
                }

                // ---- throughput history: decode + prefill, dual sparkline ----
                Card {
                    title: "Throughput"
                    icon: "trending_up"

                    Row {
                        width: parent.width
                        spacing: Theme.spacingL

                        Item {
                            width: parent.width - statsCol.width - Theme.spacingL
                            implicitHeight: 64
                            height: 64

                            StyledText {
                                visible: root.historyValues.length < 2
                                anchors.centerIn: parent
                                text: "Samples appear after the first completed request."
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }

                            DSparkline {
                                visible: root.historyValues.length >= 2
                                anchors.fill: parent
                                values: root.historyValues
                                secondaryValues: root.prefillHistoryValues
                                autoRange: true
                                historyLength: root.historyLength
                                lineColor: root.palette.decode
                                secondaryLineColor: root.palette.prefill
                                fillOpacity: 0.12
                            }
                        }

                        Row {
                            id: statsCol
                            width: 308
                            spacing: 8

                            Column {
                                width: 150
                                spacing: 4

                                StatRow {
                                    width: parent.width
                                    label: "Draft OK"
                                    value: root.draftAccept || "—"
                                }
                                StatRow {
                                    width: parent.width
                                    label: "Cached"
                                    value: root.fmtTokens(root.timings.cache_n)
                                }
                                StatRow {
                                    width: parent.width
                                    label: "Last req"
                                    value: root.fmtTime(root.act.last_request_at)
                                }
                            }

                            Column {
                                width: 150
                                spacing: 4

                                StatRow {
                                    width: parent.width
                                    label: "PCIe"
                                    value: root.pcieLink
                                }
                                StatRow {
                                    width: parent.width
                                    label: "Disk rd/wr"
                                    value: root.diskRate()
                                }
                                StatRow {
                                    width: parent.width
                                    label: "Engine"
                                    value: root.st.engine || "—"
                                }
                            }
                        }
                    }
                }

                // ---- host I/O history: PCIe and disk over time ----
                Card {
                    title: "Host I/O"
                    icon: "storage"

                    Row {
                        width: parent.width
                        spacing: Theme.spacingL

                        Item {
                            width: parent.width - ioLegend.width - Theme.spacingL
                            implicitHeight: 56
                            height: 56

                            StyledText {
                                visible: root.hwHistoryValues.pcieRx.length < 2
                                anchors.centerIn: parent
                                text: "Samples appear once the daemon has polled with a key."
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }

                            DSparkline {
                                visible: root.hwHistoryValues.pcieRx.length >= 2
                                anchors.fill: parent
                                values: root.hwHistoryValues.pcieRx
                                secondaryValues: root.hwHistoryValues.diskRd
                                autoRange: true
                                historyLength: root.historyLength
                                lineColor: root.palette.pcie
                                secondaryLineColor: root.palette.disk
                                fillOpacity: 0.12
                            }
                        }

                        Column {
                            id: ioLegend
                            width: 170
                            spacing: 4

                            LegendRow {
                                width: parent.width
                                color: root.palette.pcie
                                label: "PCIe rx"
                                value: root.fmtRate(root.hw.gpu_pcie_rx_mb)
                            }
                            LegendRow {
                                width: parent.width
                                color: root.palette.pcie
                                label: "PCIe tx"
                                value: root.fmtRate(root.hw.gpu_pcie_tx_mb)
                            }
                            LegendRow {
                                width: parent.width
                                color: root.palette.disk
                                label: "Disk rd"
                                value: root.fmtRate(root.hw.disk_read_mb)
                            }
                            LegendRow {
                                width: parent.width
                                color: root.palette.disk
                                label: "Disk wr"
                                value: root.fmtRate(root.hw.disk_write_mb)
                            }
                        }
                    }
                }
            }
        }
    }
}