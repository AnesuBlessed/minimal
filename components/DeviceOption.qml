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
    property color accent: Theme.primary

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
    border.color: activeFocus ? Qt.alpha(Theme.primary, 0.6) : Theme.hairline

    RowLayout {
        anchors.fill: parent
        anchors.margins: Theme.space2
        spacing: Theme.space2

        Text {
            text: root.busy ? Icons.spinner : root.icon
            color: root.selected ? root.accent : Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)

            RotationAnimation on rotation {
                running: root.busy && !Config.appearance.reducedMotion
                loops: Animation.Infinite
                from: 0
                to: 360
                duration: 900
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
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(10, false)
                font.weight: Font.DemiBold
            }
            Text {
                Layout.fillWidth: true
                text: root.detail
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(8, false)
            }
        }

        Text {
            text: root.selected ? "✓" : "›"
            color: root.selected ? root.accent : Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(root.selected ? 12 : 17, false)
            font.weight: Font.DemiBold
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
