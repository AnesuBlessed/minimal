import QtQuick
import QtQuick.Layouts
import "../core"

Item {
    id: root

    property string label: "SYSTEM"
    property string value: "Unavailable"
    property color accent: Theme.primary

    implicitHeight: 18
    Accessible.role: Accessible.StaticText
    Accessible.name: root.label + ": " + root.value

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space2

        Rectangle {
            Layout.preferredWidth: 2
            Layout.preferredHeight: 10
            Layout.alignment: Qt.AlignVCenter
            radius: 1
            color: root.accent
        }
        Text {
            Layout.preferredWidth: 54
            text: root.label
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Typefaces.headingSemiBold
            font.pixelSize: Config.island.expandedPixelSize(8, false)
            font.weight: Font.DemiBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 0.5
        }
        Text {
            Layout.fillWidth: true
            text: root.value
            textFormat: Text.PlainText
            color: Theme.surfaceText
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.weight: Font.Medium
            font.pixelSize: Config.island.expandedPixelSize(9, false)
        }
    }
}
