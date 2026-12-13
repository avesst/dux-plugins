// Strata Monitor - settings
// Note: the API key is intentionally NOT a setting here. It is read at
// runtime from the keyring (secret-tool) or a key file, so it never lands
// in DMS's plaintext settings.json.
import QtQuick
import qs.Common
import qs.Widgets
import qs.DCommon.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "strataMonitor"

    PluginGlobalVar {
        id: statusVar
        varName: "strataStatus"
        defaultValue: "{}"
    }

    // Live connection status (readable even while the pill is hidden offline)
    readonly property var payload: {
        try { return JSON.parse(statusVar.value || "{}") } catch (e) { return {} }
    }

    StyledText {
        width: parent.width
        text: "Strata Monitor"
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Theme.fontWeightMedium
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        text: "Reads GET /v1/status from your Strata server (GET /health as an unauthenticated fallback when no API key is available)."
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    StringSetting {
        settingKey: "baseUrl"
        label: "Strata URL"
        description: "Base URL of your Strata server (no trailing slash)"
        placeholder: "http://strata.example.com:8080"
        defaultValue: "http://127.0.0.1:8080"
    }

    SliderSetting {
        settingKey: "pollSeconds"
        label: "Refresh interval"
        description: "Seconds between status refreshes while the popout is open"
        defaultValue: 5
        minimum: 1
        maximum: 60
    }

    SliderSetting {
        settingKey: "closedPollSeconds"
        label: "Refresh interval (popout closed)"
        description: "Seconds between status refreshes while the popout is closed"
        defaultValue: 15
        minimum: 5
        maximum: 300
    }

    SelectionSetting {
        settingKey: "apiKeySource"
        label: "API key source"
        description: "Where the server's API key is read from at runtime. Choose 'None' if the server has no API key."
        defaultValue: "none"
        options: [
            { label: "None", value: "none" },
            { label: "System keyring (secret-tool)", value: "keyring" },
            { label: "File", value: "file" }
        ]
    }

    StringSetting {
        settingKey: "keyringAttrs"
        label: "Keyring attributes"
        description: "Attribute pairs passed to secret-tool lookup (space separated)"
        placeholder: "service strata"
        defaultValue: "service strata"
    }

    StringSetting {
        settingKey: "tokenFile"
        label: "Key file"
        description: "Path to a file containing the API key (used when source is File)"
        placeholder: "~/.config/strata/api-key"
        defaultValue: "~/.config/strata/api-key"
    }

    Column {
        width: parent.width
        spacing: 2

        StyledText {
            text: "Connection status"
            font.pixelSize: Theme.fontSizeSmall
            font.weight: Font.DemiBold
            color: Theme.surfaceText
        }

        StyledText {
            text: {
                const p = root.payload
                if (p.ok === undefined)
                    return "Waiting for daemon…"
                if (p.ok === false)
                    return "Offline: " + (p.detail || "Strata unreachable")
                if (p.needsKey === true)
                    return "Reachable, but the API key is missing or wrong — only basic status is shown."
                const at = new Date(p.at || 0)
                return "Online (last check " + at.toLocaleTimeString(Qt.locale(), "HH:mm:ss") + ")"
            }
            font.pixelSize: Theme.fontSizeSmall
            color: root.payload.ok === true ? Theme.primary : Theme.surfaceVariantText
            wrapMode: Text.WordWrap
            width: parent.width
        }
    }

    StyledText {
        width: parent.width
        text: "Key storage (used by the selected source):\n  keyring: secret-tool store --label='Strata API' service strata account api\n  file:    mkdir -p ~/.config/strata && umask 077 && printf 'YOUR_KEY' > ~/.config/strata/api-key\nThe key is held in memory only and never written to DMS settings."
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }
}