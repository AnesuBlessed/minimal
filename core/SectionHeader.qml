import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"

// A section heading: a poster Kicker with an optional trailing hint and a
// chevron that marks the section as a link. Replaces the same RowLayout +
// Kicker + trailing Text + chevron pattern repeated across every panel page.
RowLayout {
    id: root
    property string text: ""
    property string trailing: ""
    property color trailingColor: Theme.surfaceVariantText
    // Show the chevron (link indicator). Default true; dashboard cards use it.
    property bool showChevron: true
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
        visible: root.showChevron
        text: Icons.chevronRight
        color: Qt.alpha(Theme.surfaceVariantText, 0.7)
        font.family: Icons.family
        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, true)
    }
}
