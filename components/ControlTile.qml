import QtQuick
import QtQuick.Layouts
import "../core"

Rectangle {
    id: root

    property string title: ""
    property string detail: ""
    property string icon: ""
    property bool checked: false
    property bool available: true
    property color accent: Theme.surfaceText
    property bool expandable: false
    property bool expanded: false

    signal activated()
    signal toggleRequested()

    activeFocusOnTab: available
    opacity: available ? 1 : 0.42
    // Pressed feedback matches the dashboard tiles: a small settle under
    // the finger, on the shared press timing.
    property bool pressedNow: false
    scale: pressedNow && available ? 0.98 : 1
    radius: Theme.radiusMedium
    Accessible.role: Accessible.Button
    Accessible.name: title + ": " + detail
        + (checked ? ", on" : ", off")
        + (available ? "" : ", unavailable")
    Accessible.onPressAction: if (available) root.activated()
    // Quiet: state is carried by the icon disc, not by tinting the tile.
    color: tileHover.hovered || activeFocus ? Theme.fillHover : Theme.fillSubtle
    border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: activeFocus ? Theme.primary : Theme.hairline

    RowLayout {
        anchors.fill: parent
        anchors.margins: Theme.space2
        spacing: Theme.space2

        Rectangle {
            id: iconButton
            objectName: "control-tile-icon-box"
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
            radius: width / 2
            // Monochrome: an "on" control is an inverted disc, not a tint.
            color: root.checked ? Theme.surfaceText : Theme.fillHover

            Behavior on color { ColorAnimation { duration: Animations.fast } }

            Text {
                id: tileIcon
                objectName: "control-tile-icon"
                anchors.centerIn: parent
                text: root.icon
                color: root.checked ? Theme.surface : Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                scale: Math.min(1, Math.max(0, iconButton.width - 8) / Math.max(1, width),
                    Math.max(0, iconButton.height - 8) / Math.max(1, height))
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Text {
                Layout.fillWidth: true
                text: root.title
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.weight: Font.DemiBold
                font.pixelSize: Config.island.expandedPixelSize(11, false)
            }

            Text {
                Layout.fillWidth: true
                text: root.detail
                color: Theme.surfaceText
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                font.weight: Font.Medium
            }
        }
        Text {
            visible: root.expandable
            text: Icons.chevronDown
            color: root.expanded ? Theme.surfaceText : Theme.surfaceVariantText
            rotation: root.expanded ? 180 : 0
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(13, true)

            Behavior on rotation {
                NumberAnimation {
                    duration: Animations.normal
                    easing.type: Animations.emphasizedEase
                }
            }
        }
    }

    HoverHandler {
        id: tileHover
        enabled: root.available
        cursorShape: root.available ? Qt.PointingHandCursor : Qt.ArrowCursor
    }
    TapHandler {
        enabled: root.available
        onPressedChanged: root.pressedNow = pressed
        onTapped: eventPoint => {
            root.forceActiveFocus()
            const point = eventPoint.position
            const iconHit = root.expandable && point.x >= iconButton.x
                && point.x <= iconButton.x + iconButton.width
                && point.y >= iconButton.y
                && point.y <= iconButton.y + iconButton.height
            if (iconHit)
                root.toggleRequested()
            else
                root.activated()
        }
    }
    Keys.onPressed: event => {
        if (!root.available)
            return
        if (root.expandable && event.key === Qt.Key_Space) {
            root.toggleRequested()
            event.accepted = true
        } else if (event.key === Qt.Key_Space || event.key === Qt.Key_Return
                || event.key === Qt.Key_Enter) {
            root.activated()
            event.accepted = true
        }
    }

    Behavior on color { ColorAnimation { duration: Animations.fast } }
    Behavior on border.color { ColorAnimation { duration: Animations.fast } }
    Behavior on scale { NumberAnimation { duration: Animations.press; easing.type: Animations.emphasizedEase } }
}
