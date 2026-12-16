import QtQuick
import QtQuick.Layouts
import "../core"

RowLayout {
    id: root

    property string icon: ""
    property string label: ""
    property string value: "Unavailable"

    Layout.minimumHeight: 23
    spacing: Theme.space2
    Accessible.role: Accessible.StaticText
    Accessible.name: root.label + ": " + root.value

    Text {
        text: root.icon
        color: Theme.surfaceVariantText
        font.family: Icons.family
        font.pixelSize: Config.island.expandedPixelSize(14, true)
    }
    Text {
        Layout.minimumWidth: Config.island.expandedPixelSize(58, false)
        text: root.label
        color: Theme.surfaceVariantText
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(11, false)
    }
    Text {
        Layout.fillWidth: true
        text: root.value
        textFormat: Text.PlainText
        color: Theme.surfaceText
        elide: Text.ElideRight
        wrapMode: Text.Wrap
        maximumLineCount: 2
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(11, false)
    }
}
