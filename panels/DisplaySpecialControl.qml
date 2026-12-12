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
    function mirrorTargetName(): string {
        const reference = String(display?.mirrored || "")
        if (!reference) return ""
        const target = (HyprlandService.monitors || []).find(item =>
            item?.name === reference || String(item?.id ?? "") === reference)
        return target?.name || reference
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
    radius: Theme.radiusMedium
    color: Theme.fillSubtle
    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: Theme.hairline
    ColumnLayout {
        id: body
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: Theme.space2
        Text {
            text: "Mirroring & displays"
            color: Theme.surfaceText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false); font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: "Preview projection changes before keeping them. The last active display stays on."
            color: Theme.surfaceVariantText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
        Text {
            text: "Projection options"
            color: Theme.surfaceText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            font.weight: Font.DemiBold
        }
        Flow {
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.space1
            Repeater {
                model: [
                    { kind: "extend", label: "Extend", detail: "Separate desktops" },
                    { kind: "mirror", label: "Mirror", detail: "Same image on both" },
                    { kind: "disable", label: "Disable", detail: "Turn one output off" }
                ]
                delegate: ProjectionChoice {
                    required property var modelData
                    kind: modelData.kind
                    label: modelData.label
                    detail: modelData.detail
                    selected: !!root.display && (kind === "extend"
                        ? !root.display.mirrored
                        : kind === "mirror" && !!root.display.mirrored)
                }
            }
        }
        Text {
            visible: !!root.display
            Layout.fillWidth: true
            text: root.display?.mirrored
                ? "Current: mirroring " + root.mirrorTargetName() + ". Use Extend below to restore a separate desktop."
                : "Current: extended across its own desktop. Choose a mirror target or disable this output below."
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Text {
            visible: root.errorText.length > 0; Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: root.errorText; color: Theme.error; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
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
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                }
                TextButton {
                    text: modelData.kind === "mirror" ? "Extend" : "Enable"
                    enabled: root.active && !root.previewing && !root.controllerBusy
                    onClicked: root.previewRequested("preview-special-restore", [modelData.name])
                }
            }
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: "Changes preview with a 20-second recovery."
            color: Theme.surfaceVariantText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
    }

    component ProjectionChoice: Rectangle {
        id: choice
        property string kind: "extend"
        property string label: ""
        property string detail: ""
        property bool selected: false
        readonly property real cardWidth: Math.min(150,
            Math.max(108, (root.width - Theme.space2 * 2) / 3))
        width: cardWidth
        height: 92
        radius: Theme.radiusSmall
        color: selected ? Qt.alpha(Theme.primary, 0.10) : Theme.fillSubtle
        border.width: selected ? 1 : 0
        border.color: selected ? Qt.alpha(Theme.primary, 0.75) : Theme.hairline
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ". " + detail + (selected ? ". Current mode" : "")

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Theme.space1
            spacing: 1

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 36
                Row {
                    anchors.centerIn: parent
                    spacing: 4
                    ProjectionMonitor { kind: choice.kind; displayIndex: 0 }
                    Rectangle {
                        width: 5
                        height: 1
                        anchors.verticalCenter: parent.verticalCenter
                        color: Qt.alpha(Theme.surfaceVariantText, 0.7)
                    }
                    ProjectionMonitor { kind: choice.kind; displayIndex: 1 }
                }
            }
            Text {
                Layout.fillWidth: true
                text: choice.label
                color: Theme.surfaceText
                horizontalAlignment: Text.AlignHCenter
                font.family: Typefaces.headingSemiBold
                font.weight: Font.DemiBold
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            }
            Text {
                Layout.fillWidth: true
                text: choice.detail
                color: Theme.surfaceVariantText
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(8, false)
            }
            Text {
                Layout.fillWidth: true
                visible: choice.selected
                text: "CURRENT"
                color: Theme.primary
                horizontalAlignment: Text.AlignHCenter
                font.family: Typefaces.headingSemiBold
                font.weight: Font.DemiBold
                font.pixelSize: Config.island.expandedPixelSize(7, false)
                font.letterSpacing: 0.8
            }
        }
    }

    component ProjectionMonitor: Item {
        id: monitorGlyph
        property string kind: "extend"
        property int displayIndex: 0
        readonly property bool inactive: kind === "disable" && displayIndex === 1
        width: 38
        height: 34

        Rectangle {
            id: screen
            x: 2
            y: 0
            width: 34
            height: 22
            radius: 3
            color: monitorGlyph.inactive ? Theme.fillSubtle : Theme.fillHover
            border.width: 1
            border.color: monitorGlyph.inactive
                ? Qt.alpha(Theme.hairline, 0.8) : Qt.alpha(Theme.outlineVariant, 0.9)
            opacity: monitorGlyph.inactive ? 0.48 : 1

            Rectangle {
                visible: !monitorGlyph.inactive
                anchors.left: parent.left
                anchors.leftMargin: 5
                anchors.verticalCenter: parent.verticalCenter
                width: 5
                height: 11
                radius: 1
                color: Qt.alpha(Theme.primary, 0.8)
            }
            Rectangle {
                visible: !monitorGlyph.inactive
                anchors.left: parent.left
                anchors.leftMargin: 13
                anchors.top: parent.top
                anchors.topMargin: 5
                width: 14
                height: 4
                radius: 1
                color: Qt.alpha(Theme.surfaceVariantText, 0.55)
            }
            Rectangle {
                visible: !monitorGlyph.inactive
                anchors.left: parent.left
                anchors.leftMargin: 13
                anchors.top: parent.top
                anchors.topMargin: 12
                width: 11
                height: 4
                radius: 1
                color: Qt.alpha(Theme.surfaceVariantText, 0.35)
            }
            Text {
                anchors.centerIn: parent
                visible: monitorGlyph.inactive
                text: "×"
                color: Theme.error
                font.family: Config.appearance.fontFamily
                font.pixelSize: 18
                font.weight: Font.DemiBold
            }
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 3
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 1
                text: monitorGlyph.kind === "mirror" ? "A"
                    : monitorGlyph.displayIndex === 0 ? "A" : "B"
                color: Theme.surfaceText
                font.family: Typefaces.headingSemiBold
                font.pixelSize: 7
                font.weight: Font.DemiBold
                visible: !monitorGlyph.inactive
            }
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: screen.bottom
            width: 2
            height: 4
            color: Qt.alpha(Theme.outlineVariant, monitorGlyph.inactive ? 0.35 : 0.8)
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: screen.bottom
            anchors.topMargin: 3
            width: 16
            height: 2
            radius: 1
            color: Qt.alpha(Theme.outlineVariant, monitorGlyph.inactive ? 0.35 : 0.8)
        }
    }
}
