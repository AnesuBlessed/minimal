import QtQuick
import QtQuick.Layouts
import "../core"

// Small sentence-case card heading, with an optional trailing link hint.
RowLayout {
    id: root
    property string text: ""
    property string trailing: ""
    property color trailingColor: Theme.surfaceVariantText
    spacing: Theme.space1

    Text {
        Layout.fillWidth: true
        text: root.text
        color: Theme.surfaceVariantText
        elide: Text.ElideRight
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        font.weight: Font.Medium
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
