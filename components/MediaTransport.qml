import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

// Previous / play-pause / next. Play-pause is a filled disc so it is the
// obvious target; the skips are quiet round buttons that only show a fill
// on hover or focus. `large` is the Media page size. `accent` colours the
// disc (the cover's colour on the Media page); its icon picks a readable
// foreground automatically.
Item {
    id: root

    property bool large: false
    property color accent: Theme.surfaceText
    readonly property real toggleSize: large ? 48 : 36
    readonly property real skipSize: large ? 38 : 30

    implicitWidth: row.implicitWidth
    implicitHeight: toggleSize

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: root.large ? Theme.space3 : Theme.space1

        Repeater {
            model: ["previous", "toggle", "next"]
            delegate: Item {
                id: button
                required property string modelData
                readonly property bool toggle: modelData === "toggle"
                readonly property bool enabledAction: modelData === "previous"
                    ? MediaService.canPrevious : modelData === "next"
                    ? MediaService.canNext : MediaService.canToggle
                readonly property bool hot: mediaPointer.containsMouse || activeFocus
                Layout.preferredWidth: toggle ? root.toggleSize : root.skipSize
                Layout.preferredHeight: toggle ? root.toggleSize : root.skipSize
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
                Accessible.onPressAction: activate()
                Keys.onReturnPressed: activate()
                Keys.onEnterPressed: activate()
                Keys.onSpacePressed: activate()

                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    scale: button.toggle && mediaPointer.pressed ? 0.94 : 1
                    color: button.toggle
                        ? (button.hot ? root.accent : Qt.alpha(root.accent, 0.92))
                        : button.hot ? Theme.fillHover : "transparent"
                    border.width: button.activeFocus ? 2 : 0
                    border.color: Theme.primary
                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                    Behavior on scale { NumberAnimation { duration: Animations.fast } }
                }

                Text {
                    anchors.centerIn: parent
                    // Lucide's play triangle is optically left-heavy.
                    anchors.horizontalCenterOffset: button.toggle && !MediaService.playing ? 1 : 0
                    text: button.modelData === "previous" ? Icons.skipBack
                        : button.modelData === "next" ? Icons.skipForward
                        : MediaService.playing ? Icons.pause : Icons.play
                    color: button.toggle ? Theme.foregroundFor(root.accent) : Theme.surfaceText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(
                        button.toggle ? (root.large ? 20 : 16) : (root.large ? 18 : 16), true)
                }
                MouseArea {
                    id: mediaPointer
                    anchors.fill: parent
                    enabled: button.enabledAction
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { button.forceActiveFocus(); button.activate() }
                }
            }
        }
    }
}
