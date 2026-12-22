import QtQuick
import QtQuick.Layouts
import "../core"

// A pill-shaped switch for panel headers (Keep awake, Night light). Chips
// stay in the header instead of a third tile row, which was shorter than a
// tile's icon plus its margins and squeezed the whole grid.
Rectangle {
    id: chip

    property string icon: ""
    property string label: ""
    property bool active: false
    property bool coffee: false
    signal activated()

    implicitHeight: Math.max(28, content.implicitHeight + 10)
    implicitWidth: content.implicitWidth + 24
    radius: height / 2
    color: active ? (coffee ? Qt.alpha(Theme.honey, 0.18) : Theme.surfaceText)
        : hover.hovered || activeFocus ? Theme.fillHover : Theme.fillSubtle
    border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: activeFocus ? Theme.primary : Theme.hairline

    activeFocusOnTab: true
    Accessible.role: Accessible.CheckBox
    Accessible.name: label
    Accessible.checked: active

    RowLayout {
        id: content
        anchors.centerIn: parent
        spacing: Theme.space1

        Text {
            text: chip.icon
            color: chip.active ? (chip.coffee ? Theme.honey : Theme.surface) : Theme.surfaceVariantText
            // Two small tilts on activation, no idle animation loop.
            SequentialAnimation on rotation {
                running: chip.coffee && chip.active && chip.visible && !Config.appearance.reducedMotion
                NumberAnimation { to: -12; duration: 115; easing.type: Easing.OutSine }
                NumberAnimation { to: 7; duration: 165; easing.type: Easing.InOutSine }
                NumberAnimation { to: 0; duration: 135; easing.type: Easing.OutSine }
                onStopped: if (chip.coffee) cup.rotation = 0
            }
            id: cup
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
        }
        Text {
            text: chip.label
            color: chip.active && !chip.coffee ? Theme.surface : Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.weight: Font.DemiBold
            font.pixelSize: Config.island.expandedPixelSize(11, false)
        }
    }

    HoverHandler { id: hover }
    TapHandler {
        onTapped: {
            chip.forceActiveFocus()
            chip.activated()
        }
    }
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Space || event.key === Qt.Key_Return
                || event.key === Qt.Key_Enter) {
            chip.activated()
            event.accepted = true
        }
    }
    Behavior on color { ColorAnimation { duration: Animations.fast } }
}
