import QtQuick
import QtQuick.Layouts
import "../core"

Rectangle {
    id: root

    property string title: ""
    property string detail: ""
    property string icon: Icons.bluetooth
    property bool selected: false
    property bool available: true
    property bool busy: false
    property color accent: Theme.surfaceText

    signal activated()

    activeFocusOnTab: available
    Accessible.role: Accessible.Button
    Accessible.name: title
    Accessible.description: detail + (selected ? ". Selected" : "") + (busy ? ". Busy" : "")
    Accessible.onPressAction: if (available) activated()
    opacity: available ? 1 : 0.46
    radius: Theme.radiusSmall
    color: selected ? Theme.fillSelected
        : optionHover.hovered || activeFocus
            ? Theme.fillHover : "transparent"
    border.width: activeFocus || selected ? 1 : 0
    border.color: activeFocus ? Theme.primary : Theme.hairline

    RowLayout {
        anchors.fill: parent
        anchors.margins: Theme.space2
        spacing: Theme.space2

        Text {
            id: deviceIcon
            text: root.busy ? Icons.spinner : root.icon
            color: root.selected ? root.accent : Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)

            RotationAnimation on rotation {
                id: busyAnimation
                running: deviceIcon.visible && root.busy && !Config.appearance.reducedMotion
                loops: Animation.Infinite
                from: 0
                to: 360
                duration: 900
                onStopped: deviceIcon.rotation = 0
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Text {
                Layout.fillWidth: true
                text: root.title
                color: Theme.surfaceText
                elide: Text.ElideRight
                font.family: Typefaces.softMedium
                font.pixelSize: Config.island.expandedPixelSize(11, false)
                font.weight: Font.Medium
            }
            Text {
                Layout.fillWidth: true
                text: root.detail
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Typefaces.soft
                font.pixelSize: Config.island.expandedPixelSize(9, false)
            }
        }

        Text {
            text: root.selected ? Icons.check : Icons.chevronRight
            color: root.selected ? root.accent : Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(13, true)
        }
    }

    HoverHandler { id: optionHover; enabled: root.available }
    TapHandler {
        enabled: root.available
        onTapped: {
            root.forceActiveFocus()
            root.activated()
        }
    }
    Keys.onPressed: event => {
        if (root.available && (event.key === Qt.Key_Space
                || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            root.activated()
            event.accepted = true
        }
    }

    Behavior on color { ColorAnimation { duration: Animations.fast } }
    Behavior on border.color { ColorAnimation { duration: Animations.fast } }
}
