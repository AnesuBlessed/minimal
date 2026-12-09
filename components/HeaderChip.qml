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
    signal activated()

    implicitHeight: 28
    implicitWidth: content.implicitWidth + 24
    radius: height / 2
    color: active ? Theme.surfaceText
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
            color: chip.active ? Theme.surface : Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
        }
        Text {
            text: chip.label
            color: chip.active ? Theme.surface : Theme.surfaceText
            font.family: Typefaces.headingSemiBold
            font.weight: Font.DemiBold
            font.pixelSize: Config.island.expandedPixelSize(8, false)
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.1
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
