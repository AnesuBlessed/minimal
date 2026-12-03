import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../core"
import "../components"
import "../services"

Rectangle {
    id: root
    property bool active: false
    property bool previewing: false
    property bool controllerBusy: false
    property var display: null
    property var displays: []
    property var entries: []
    property string response: ""
    property string errorText: ""
    property bool reloadAfter: false
    property bool inFlight: false
    readonly property var others: (displays || []).filter(d => d.name !== display?.name && !d.mirrored)
    signal previewRequested(string action, var args)
    function refresh(): void {
        if (!active) return
        if (query.running) { reloadAfter = true; return }
        response = ""; errorText = ""; inFlight = true
        query.running = true
    }
    onActiveChanged: if (active) refresh()
    onPreviewingChanged: if (!previewing) refresh()
    Component.onCompleted: if (active) refresh()
    Process {
        id: query
        command: [Quickshell.shellDir + "/scripts/displayctl.sh", "special-list"]
        stdout: StdioCollector { onStreamFinished: root.response = text }
        stderr: StdioCollector { onStreamFinished: root.errorText = text.trim() }
        onExited: code => {
            root.inFlight = false
            if (code === 0) {
                try { root.entries = JSON.parse(root.response).entries || [] }
                catch (e) { root.entries = []; root.errorText = "Could not read display recovery state." }
            } else { root.entries = []; if (!root.errorText) root.errorText = "Could not read display recovery state." }
            if (root.reloadAfter) { root.reloadAfter = false; Qt.callLater(root.refresh) }
        }
        onRunningChanged: if (!running && root.inFlight) {
            root.inFlight = false; root.errorText = "Could not start display helper."
        }
    }
    Connections {
        target: HyprlandService
        function onTopologyChanged(): void { if (root.active) refreshTimer.restart() }
    }
    Timer { id: refreshTimer; interval: 200; onTriggered: root.refresh() }
    implicitHeight: body.implicitHeight + Theme.space3 * 2
    radius: Theme.radiusLarge
    color: Qt.alpha(Theme.surfaceContainer, 0.8)
    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: Qt.alpha(Theme.outlineVariant, 0.48)
    ColumnLayout {
        id: body
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: Theme.space2
        Text {
            text: "Mirroring & displays"
            color: Theme.surfaceText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(14, false); font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: "Select an extended display above to mirror or disable it. Changes move workspaces and are previewed with a 20-second recovery. The last display cannot be disabled."
            color: Theme.surfaceVariantText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
        Text {
            visible: root.errorText.length > 0; Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: root.errorText; color: Theme.error; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
        Flow {
            Layout.fillWidth: true; Layout.preferredHeight: childrenRect.height; spacing: Theme.space1
            Repeater {
                model: root.others
                delegate: TextButton {
                    required property var modelData
                    text: "Mirror on " + modelData.name
                    enabled: root.active && root.display && !root.display.mirrored && root.displays.length >= 2 && !root.previewing && !root.controllerBusy
                    onClicked: root.previewRequested("preview-mirror", [root.display.name, modelData.name])
                }
            }
            TextButton {
                text: root.display ? "Disable " + root.display.name : "Disable display"
                enabled: root.active && root.display && !root.display.mirrored && root.displays.length >= 2 && !root.previewing && !root.controllerBusy
                onClicked: root.previewRequested("preview-disable", [root.display.name])
            }
        }
        Repeater {
            model: root.entries
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true; wrapMode: Text.WordWrap; textFormat: Text.PlainText
                    text: modelData.name + (modelData.kind === "mirror" ? (modelData.anchor ? " mirrors " + modelData.anchor : " is mirroring") : " is disabled")
                    color: Theme.surfaceText; font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                }
                TextButton {
                    text: modelData.kind === "mirror" ? "Stop mirroring" : "Enable"
                    enabled: root.active && !root.previewing && !root.controllerBusy
                    onClicked: root.previewRequested("preview-special-restore", [modelData.name])
                }
            }
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: "For displays changed outside Zenith, Enable or Stop mirroring previews an advertised mode beside the current layout. A timed recovery restores the prior disabled or mirrored state."
            color: Theme.surfaceVariantText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
    }
}
