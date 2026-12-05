import QtQuick
import QtQuick.Layouts
import "../core"

Rectangle {
    id: root

    property string label: ""
    property string value: ""
    property string detail: ""
    property string icon: ""
    // Kept for callers that still pass one; Quiet metrics are monochrome.
    property color accent: Theme.surfaceVariantText

    implicitHeight: 66
    radius: Theme.radiusMedium
    color: Theme.fillSubtle
    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: Theme.hairline

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: 1

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space1
            Text {
                text: root.icon
                color: Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption + 1, true)
            }
            Text {
                Layout.fillWidth: true
                text: root.label
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            }
        }
        Text {
            Layout.fillWidth: true
            text: root.value
            color: Theme.surfaceText
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
            font.weight: Font.Medium
            font.features: { "tnum": 1 }
        }
        Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: root.detail
            color: Qt.alpha(Theme.surfaceVariantText, 0.8)
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption - 1, false)
        }
    }
}
