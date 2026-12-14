import QtQuick
import QtQuick.Layouts
import "../core"

// One device fact on the System page: a tinted icon tile, a tracked label and
// the value. The tile gives the list a rhythm without another accent bar.
Item {
    id: root

    property string icon: ""
    property string label: "SYSTEM"
    property string value: "Unavailable"
    property color accent: Theme.primary

    implicitHeight: 22
    Accessible.role: Accessible.StaticText
    Accessible.name: root.label + ": " + root.value

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space2

        Rectangle {
            Layout.preferredWidth: 20
            Layout.preferredHeight: 20
            Layout.alignment: Qt.AlignVCenter
            radius: 5
            color: Qt.alpha(root.accent, 0.12)
            border.width: 1
            border.color: Qt.alpha(root.accent, 0.24)

            Text {
                anchors.centerIn: parent
                text: root.icon
                color: root.accent
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(10, true)
            }
        }
        Text {
            Layout.preferredWidth: 58
            text: root.label
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Typefaces.headingSemiBold
            font.pixelSize: Config.island.expandedPixelSize(Theme.textMicro, false)
            font.weight: Font.DemiBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 0.7
        }
        Text {
            Layout.fillWidth: true
            text: root.value
            textFormat: Text.PlainText
            color: Theme.surfaceText
            elide: Text.ElideRight
            font.family: Typefaces.softMedium
            font.weight: Font.Medium
            font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
    }
}
