import QtQuick
import "../core"

Rectangle {
    id: root
    property alias text: label.text
    property alias labelFontFamily: label.font.family
    property bool compact: false
    property bool showFocusIndicator: true
    property bool showBorder: true
    property bool busy: false
    property string accessibleName: label.text
    signal clicked()

    activeFocusOnTab: enabled && !busy
    Accessible.role: Accessible.Button
    Accessible.name: accessibleName
    Accessible.description: busy ? "Busy" : ""
    Accessible.onPressAction: if (enabled && !busy) clicked()
    implicitWidth: label.implicitWidth
        + (compact ? Theme.space3 * 2 : Theme.space4 * 2)
    implicitHeight: compact ? 26 : 28
    radius: height / 2
    color: pointer.hovered ? Theme.fillHover : Theme.fillSubtle
    border.width: (activeFocus && showFocusIndicator) || showBorder ? 1 : 0
    border.color: activeFocus && showFocusIndicator
        ? Qt.alpha(Theme.primary, 0.78)
        : Theme.hairline

    Keys.onReturnPressed: if (!busy) clicked()
    Keys.onEnterPressed: if (!busy) clicked()
    Keys.onSpacePressed: if (!busy) clicked()

    Text {
        id: label
        anchors.centerIn: parent
        color: Theme.surfaceText
        font.family: Typefaces.softMedium
        font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
        font.weight: Font.Medium
    }

    SequentialAnimation on opacity {
        id: busyAnimation
        running: root.visible && root.busy && !Config.appearance.reducedMotion
        loops: Animation.Infinite
        NumberAnimation { from: 1; to: 0.82; duration: 500 }
        NumberAnimation { from: 0.82; to: 1; duration: 500 }
        onStopped: root.opacity = 1
    }

    HoverHandler { id: pointer }
    TapHandler {
        enabled: !root.busy
        onTapped: {
            root.forceActiveFocus()
            root.clicked()
        }
    }

    Behavior on color { ColorAnimation { duration: Animations.fast } }
}
