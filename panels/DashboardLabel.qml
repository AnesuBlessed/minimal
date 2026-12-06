import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"

// Small card heading as a poster kicker (tracked Montserrat capitals), with
// an optional trailing hint and the chevron that marks the card as a link.
RowLayout {
    id: root
    property string text: ""
    property string trailing: ""
    property color trailingColor: Theme.surfaceVariantText
    spacing: Theme.space1

    Kicker {
        Layout.fillWidth: true
        text: root.text
    }
    Text {
        visible: root.trailing.length > 0
        text: root.trailing
        color: root.trailingColor
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        font.weight: Font.Medium
        font.features: { "tnum": 1 }
    }
    Text {
        text: Icons.chevronRight
        color: Qt.alpha(Theme.surfaceVariantText, 0.7)
        font.family: Icons.family
        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, true)
    }
}
