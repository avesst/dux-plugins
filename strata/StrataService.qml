// Strata Monitor - daemon surface
// Polls the Strata server (GET /v1/status, falling back to GET /health when
// no API key is available) and publishes the result via PluginService global
// vars for the bar widget and settings to read.
import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Plugins

PluginComponent {
    id: root

    property var popoutService: null

    // console.log does not reach the journal for daemon instances; use Log.
    readonly property var log: Log.scoped("StrataMonitor")

    // ---- settings (persisted by StrataSettings.qml) ----
    readonly property string baseUrl: String(pluginData.baseUrl || "http://127.0.0.1:8080").replace(/\/+$/, "")
    readonly property int pollSeconds: pluginData.pollSeconds || 5
    readonly property int closedPollSeconds: pluginData.closedPollSeconds || 15
    readonly property string apiKeySource: pluginData.apiKeySource || "none"
    readonly property string keyringAttrs: pluginData.keyringAttrs || "service strata"
    readonly property string tokenFile: pluginData.tokenFile || "~/.config/strata/api-key"

    property string apiKey: ""
    property bool panelOpen: false

    Timer {
        id: pollTimer
        interval: (root.panelOpen ? root.pollSeconds : root.closedPollSeconds) * 1000
        repeat: true
        running: false
        triggeredOnStart: false
        onTriggered: root.poll()
    }

    Component.onCompleted: {
        root.log.info("daemon starting, baseUrl=" + root.baseUrl + ", keySource=" + root.apiKeySource)
        root.refreshApiKey()
        pollTimer.start()
    }

    onPluginDataChanged: {
        root.refreshApiKey()
        pollTimer.restart()
    }

    Connections {
        target: PluginService
        function onGlobalVarChanged(pluginId, varName) {
            if (pluginId !== root.pluginId || varName !== "strataPanelOpen")
                return
            root.panelOpen = PluginService.getGlobalVar(root.pluginId, "strataPanelOpen", false) === true
            pollTimer.restart()
        }
    }

    // ---- health / shared state ----

    // Marker file lets the bar pill's visibilityCommand (plain `test -f`, no
    // network) show/hide the pill with DMS's built-in mechanism. Only touched
    // on state transitions, not on every poll.
    readonly property string onlineMarker: "/.cache/strata-monitor-online"
    property int lastHealthOk: -1 // -1 unknown, 0 down, 1 up

    function markOnline() {
        if (root.lastHealthOk === 1)
            return
        root.lastHealthOk = 1
        root.log.info("server reachable, marking online")
        Proc.runCommand("strataMonitor.marker", ["sh", "-c", "mkdir -p $HOME/.cache && date -Is > $HOME" + root.onlineMarker])
    }

    function setHealth(ok, detail) {
        PluginService.setGlobalVar(root.pluginId, "strataStatus", JSON.stringify({
            ok: ok,
            needsKey: false,
            detail: detail || "",
            at: Date.now(),
            status: null,
            history: root.speedHistory,
            hwHistory: root.hwHistory
        }))
        if (!ok) {
            if (root.lastHealthOk === 0)
                return
            root.lastHealthOk = 0
            root.log.warn("server unreachable: " + (detail || ""))
            Proc.runCommand("strataMonitor.marker", ["sh", "-c", "rm -f $HOME" + root.onlineMarker])
        } else {
            root.markOnline()
        }
    }

    // Rolling per-poll samples for the popout charts. Memory only, trimmed
    // to the most recent historyLength polls. Each entry: { at, v, s } where
    // v is decode t/s and s is prefill t/s from the same finished request
    // (both null when no request finished since the previous poll).
    property var speedHistory: []
    // Parallel series from /metrics hardware telemetry (1s-resolution on the
    // server; we keep one sample per poll): PCIe rx/tx MB/s, disk rd/wr MB/s.
    property var hwHistory: []
    readonly property int historyLength: 90

    function recordSpeed(s) {
        const t = (s && s.last_timings) || {}
        const n = t.predicted_n
        const ms = t.predicted_ms
        if (typeof n !== "number" || typeof ms !== "number" || n < 2 || ms <= 0)
            return
        const pn = t.prompt_n
        const pms = t.prompt_ms
        const prefill = typeof pn === "number" && typeof pms === "number" && pn >= 2 && pms > 0
            ? pn / (pms / 1000) : null
        const h = root.speedHistory.concat([{ at: Date.now(), v: n / (ms / 1000), s: prefill }])
        root.speedHistory = h.length > root.historyLength ? h.slice(h.length - root.historyLength) : h
    }

    function recordHardware(hw) {
        if (!hw)
            return
        const num = v => typeof v === "number" ? v : null
        const entry = {
            at: Date.now(),
            pcieRx: num(hw.gpu_pcie_rx_mb),
            pcieTx: num(hw.gpu_pcie_tx_mb),
            diskRd: num(hw.disk_read_mb),
            diskWr: num(hw.disk_write_mb)
        }
        const h = root.hwHistory.concat([entry])
        root.hwHistory = h.length > root.historyLength ? h.slice(h.length - root.historyLength) : h
    }

    function publishStatus(s, needsKey, hardware, hwStatic) {
        if (!needsKey) {
            root.recordSpeed(s)
            root.recordHardware(hardware)
        }
        PluginService.setGlobalVar(root.pluginId, "strataStatus", JSON.stringify({
            ok: true,
            needsKey: needsKey === true,
            detail: "",
            at: Date.now(),
            status: s,
            hardware: hardware || null,
            metrics_static: hwStatic || null,
            history: root.speedHistory,
            hwHistory: root.hwHistory
        }))
        root.markOnline()
    }

    // ---- credentials ----
    // The API key is never stored in DMS settings (settings.json is plaintext).
    // It is fetched at runtime from the keyring (secret-tool) or a user file,
    // held in memory only. Unlike openHAB, a missing key is not an error:
    // /health is unauthenticated, so the server still shows as reachable and
    // only the richer /v1/status is withheld (the widget flags "needs key").

    // A failed lookup (e.g. keyring still locked at login) is retried with
    // backoff so the plugin recovers without a settings change or restart.
    property int tokenRetryMs: 5000

    Timer {
        id: tokenRetry
        onTriggered: root.refreshApiKey()
    }

    function scheduleTokenRetry() {
        tokenRetry.interval = root.tokenRetryMs
        tokenRetry.restart()
        root.tokenRetryMs = Math.min(root.tokenRetryMs * 2, 300000)
    }

    function refreshApiKey() {
        if (root.apiKeySource === "none") {
            root.apiKey = ""
            tokenRetry.stop()
            root.tokenRetryMs = 5000
            return
        }
        if (root.apiKeySource === "file") {
            root.log.info("reading API key from " + root.tokenFile)
            Proc.runCommand("strataMonitor.token", ["sh", "-c", "cat " + root.tokenFile + " 2>/dev/null"], (out, code) => {
                const t = out.trim()
                if (code === 0 && t.length > 0) {
                    root.apiKey = t
                    root.tokenRetryMs = 5000
                } else {
                    root.apiKey = ""
                    root.log.warn("key file missing/unreadable, will retry")
                    root.scheduleTokenRetry()
                }
            }, 0)
            return
        }
        const attrs = root.keyringAttrs.trim().split(/\s+/).filter(a => a.length > 0)
        root.log.info("reading API key from keyring (" + root.keyringAttrs + ")")
        Proc.runCommand("strataMonitor.token", ["secret-tool", "lookup"].concat(attrs), (out, code) => {
            const t = out.trim()
            if (code === 0 && t.length > 0) {
                root.apiKey = t
                root.tokenRetryMs = 5000
            } else {
                root.apiKey = ""
                root.log.warn("no key from keyring, will retry")
                root.scheduleTokenRetry()
            }
        }, 0)
    }

    // ---- REST ----

    readonly property int requestTimeoutMs: 15000
    property bool pollBusy: false
    property var pollXhr: null
    property real pollStartedAt: 0
    property int pollGen: 0

    function get(path, cb) {
        const xhr = new XMLHttpRequest()
        xhr.open("GET", root.baseUrl + path)
        if (root.apiKey.length > 0)
            xhr.setRequestHeader("Authorization", "Bearer " + root.apiKey)
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            if (xhr.status === 0) {
                cb("Strata unreachable (network error)")
                return
            }
            if (xhr.status === 401) {
                cb("auth")
                return
            }
            if (xhr.status >= 200 && xhr.status < 300) {
                cb(null, xhr.responseText)
            } else {
                cb("HTTP " + xhr.status + (xhr.responseText ? ": " + xhr.responseText.slice(0, 160) : ""))
            }
        }
        xhr.send()
        return xhr
    }

    // XMLHttpRequest has no timeout, so a stalled request would keep pollBusy
    // set forever. Abort it once it is older than this; pollGen makes the
    // aborted request's callback a no-op.
    function poll() {
        if (root.pollBusy) {
            if (Date.now() - root.pollStartedAt < root.requestTimeoutMs)
                return
            root.log.warn("request timed out, aborting")
            const stale = root.pollXhr
            root.pollGen++
            root.pollBusy = false
            root.pollXhr = null
            root.setHealth(false, "Strata request timed out")
            if (stale)
                stale.abort()
            return
        }
        const gen = ++root.pollGen
        root.pollBusy = true
        root.pollStartedAt = Date.now()
        root.pollXhr = root.get("/v1/status", (err, text) => {
            if (gen !== root.pollGen)
                return
            root.pollBusy = false
            root.pollXhr = null
            if (err === "auth") {
                // No (or wrong) API key: /health is unauthenticated and gives
                // reachability, model and loaded state without the key.
                root.get("/health", (hErr, hText) => {
                    if (gen !== root.pollGen)
                        return
                    if (hErr) {
                        root.setHealth(false, hErr)
                        return
                    }
                    try {
                        root.publishStatus(JSON.parse(hText), true)
                    } catch (e) {
                        root.setHealth(false, "bad response: " + e)
                    }
                })
                return
            }
            if (err) {
                root.setHealth(false, err)
                return
            }
            let parsed
            try {
                parsed = JSON.parse(text)
            } catch (e) {
                root.setHealth(false, "bad response: " + e)
                return
            }
            // /metrics carries host telemetry (PCIe, disk, CPU) the status
            // endpoint lacks. It needs the same key; a failed metrics fetch
            // must not hide the status, so publish without hardware then.
            root.get("/metrics", (mErr, mText) => {
                if (gen !== root.pollGen)
                    return
                let hardware = null
                let hwStatic = null
                if (!mErr) {
                    try {
                        const m = JSON.parse(mText)
                        hardware = m.hardware || null
                        hwStatic = m.hardware_static || null
                    } catch (e) {
                        hardware = null
                        hwStatic = null
                    }
                }
                root.publishStatus(parsed, false, hardware, hwStatic)
            })
        })
    }
}