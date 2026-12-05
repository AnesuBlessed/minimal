import QtQuick
import QtQuick.Layouts
import "../core"

Rectangle {
    id: root

    property string label: ""
    property string detail: ""
    property bool selected: false
    property bool available: true
    property bool compact: false
    property color accent: Theme.primary
    signal activated()

    activeFocusOnTab: available
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.description: (selected ? "Selected. " : "") + detail
    Accessible.onPressAction: if (available) activated()
    implicitWidth: choiceLabel.implicitWidth
        + (compact ? Theme.space3 * 2 : Theme.space4 * 2)
    implicitHeight: compact ? 28 : detail.length > 0 ? 48 : 30
    radius: Theme.radiusSmall
    opacity: available ? 1 : 0.42
    color: selected ? Theme.fillSelected
        : hover.hovered || activeFocus ? Theme.fillHover
        : "transparent"
    border.width: activeFocus || selected ? 1 : 0
    border.color: activeFocus ? Qt.alpha(accent, 0.82) : Theme.hairline

    Keys.onReturnPressed: if (available) activated()
    Keys.onEnterPressed: if (available) activated()
    Keys.onSpacePressed: if (available) activated()

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space2
        spacing: 1

        Text {
            id: choiceLabel
            Layout.fillWidth: true
            text: root.label
            horizontalAlignment: Text.AlignHCenter
            color: root.selected ? Theme.surfaceText
                : Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
            font.weight: root.selected ? Font.DemiBold : Font.Medium
            elide: Text.ElideRight
        }
        Text {
            visible: root.detail.length > 0
            Layout.fillWidth: true
            text: root.detail
            horizontalAlignment: Text.AlignHCenter
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            elide: Text.ElideRight
        }
    }

    HoverHandler { id: hover; enabled: root.available }
    TapHandler {
        enabled: root.available
        onTapped: {
            root.forceActiveFocus()
            root.activated()
        }
    }
    Behavior on color { ColorAnimation { duration: Animations.fast } }
    Behavior on border.color { ColorAnimation { duration: Animations.fast } }
}
