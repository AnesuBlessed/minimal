import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

Rectangle {
    id: root

    implicitWidth: 120
    implicitHeight: 38
    radius: Theme.radiusMedium
    color: "transparent"

    RowLayout {
        anchors.centerIn: parent
        spacing: Theme.space1

        Repeater {
            model: ["previous", "toggle", "next"]
            delegate: Item {
                required property string modelData
                readonly property bool enabledAction: modelData === "previous"
                    ? MediaService.canPrevious : modelData === "next"
                    ? MediaService.canNext : MediaService.canToggle
                Layout.preferredWidth: modelData === "toggle" ? 36 : 30
                Layout.preferredHeight: modelData === "toggle" ? 34 : 30
                opacity: enabledAction ? 1 : 0.35
                activeFocusOnTab: enabledAction
                Accessible.role: Accessible.Button
                Accessible.name: modelData === "previous" ? "Previous track"
                    : modelData === "next" ? "Next track"
                    : MediaService.playing ? "Pause" : "Play"
                function activate(): void {
                    if (!enabledAction) return
                    if (modelData === "previous") MediaService.previous()
                    else if (modelData === "next") MediaService.next()
                    else MediaService.togglePlaying()
                }
                Keys.onReturnPressed: activate()
                Keys.onEnterPressed: activate()
                Keys.onSpacePressed: activate()
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusSmall
                    color: parent.modelData === "toggle"
                        ? (mediaPointer.containsMouse ? Theme.fillSelected : Theme.fillHover)
                        : mediaPointer.containsMouse || parent.activeFocus
                            ? Theme.fillHover : "transparent"
                    border.width: parent.activeFocus ? 1 : 0
                    border.color: Theme.primary
                }

                Text {
                    anchors.centerIn: parent
                    text: modelData === "previous" ? Icons.skipBack
                        : modelData === "next" ? Icons.skipForward
                        : MediaService.playing ? Icons.pause : Icons.play
                    color: Theme.surfaceText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(16, true)
                }
                MouseArea {
                    id: mediaPointer
                    anchors.fill: parent
                    enabled: enabledAction
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { parent.forceActiveFocus(); parent.activate() }
                }
            }
        }
    }
}
