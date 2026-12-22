import QtQuick
import QtQuick.Layouts
import "../core"

Item {
    id: root

    property string icon: ""
    property string value: ""
    property color valueColor: Theme.surfaceVariantText
    property color accent: Theme.primary
    property real textScale: 1
    property real iconScale: 1
    property real iconVerticalOffset: 0
    property bool showValue: value.length > 0

    implicitWidth: statusRow.implicitWidth
    implicitHeight: statusRow.implicitHeight

    RowLayout {
        id: statusRow
        anchors.centerIn: parent
        spacing: Theme.space1

        Text {
            Layout.alignment: Qt.AlignVCenter
            text: root.icon
            color: root.accent
            font.family: Icons.family
            font.pixelSize: Math.round(Theme.iconSmall * root.iconScale)
            transform: Translate { y: root.iconVerticalOffset }
        }

        Text {
            visible: root.showValue
            text: root.value
            color: root.valueColor
            font.family: Config.appearance.fontFamily
            font.pixelSize: Math.round(Theme.textSmall * root.textScale)
            font.weight: Font.Medium
            font.features: { "tnum": 1 }
        }
    }
}
