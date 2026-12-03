import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../core"
import "../components"

Rectangle {
    id: root
    property bool active: false
    property bool busy: false
    property bool enabledAuto: false
    property string displayName: ""
    property string operation: ""
    property string output: ""
    property string errorText: ""
    property bool inFlight: false
    property bool reloadAfter: false
    function run(action: string): void {
        if (!active) return
        if (query.running || inFlight) { if (action === "auto-status") reloadAfter = true; return }
        if (action !== "auto-status" && busy) return
        operation = action; output = ""; errorText = ""; inFlight = true
        query.command = [Quickshell.shellDir + "/scripts/displayctl.sh", action]
        query.running = true
    }
    onActiveChanged: if (active) run("auto-status")
    Component.onCompleted: if (active) run("auto-status")
    Process {
        id: query
        stdout: StdioCollector { onStreamFinished: root.output = text }
        stderr: StdioCollector { onStreamFinished: root.errorText = text.trim() }
        onExited: code => {
            root.inFlight = false
            if (code === 0) {
                try {
                    const result = JSON.parse(root.output)
                    if (typeof result.enabled !== "boolean") throw new Error("invalid status")
                    root.enabledAuto = result.enabled; root.displayName = result.name || ""
                } catch (e) { root.errorText = "Could not read automatic display settings." }
            } else if (!root.errorText) root.errorText = "Automatic display settings failed."
            if (root.reloadAfter) { root.reloadAfter = false; Qt.callLater(() => root.run("auto-status")) }
        }
        onRunningChanged: if (!running && root.inFlight) { root.inFlight = false; root.errorText = "Could not start display helper." }
    }
    implicitHeight: body.implicitHeight + Theme.space3 * 2
    radius: Theme.radiusLarge; color: Qt.alpha(Theme.surfaceContainer, 0.8)
    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: Qt.alpha(Theme.outlineVariant, 0.48)
    ColumnLayout {
        id: body; anchors.fill: parent; anchors.margins: Theme.space3; spacing: Theme.space2
        Text {
            text: "Automatic display restore"; color: Theme.surfaceText
            font.family: Config.appearance.fontFamily; font.pixelSize: Config.island.expandedPixelSize(14, false); font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: root.enabledAuto ? "Enabled for " + root.displayName + ". Kept display changes are saved automatically and restored at login when the same display is the only connected output."
                : "Opt in to save kept settings and restore them at login. Currently supports one connected display with a manufacturer, model and serial number."
            color: Theme.surfaceVariantText; font.family: Config.appearance.fontFamily; font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: "The restored settings override monitor rules for this session; your configuration files are not changed. Multi-display, mirror and disabled states are not restored automatically."
            color: Theme.surfaceVariantText; font.family: Config.appearance.fontFamily; font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
        Text {
            visible: root.errorText.length > 0; Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: root.errorText; color: Theme.error; font.family: Config.appearance.fontFamily; font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
        TextButton {
            text: root.enabledAuto ? "Turn off automatic restore" : "Enable automatic restore"
            enabled: root.active && !root.inFlight && !root.busy
            onClicked: root.run(root.enabledAuto ? "auto-disable" : "auto-enable")
        }
    }
}
