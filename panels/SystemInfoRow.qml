import QtQuick
import QtQuick.Layouts
import "../core"

Item {
    id: root

    property string label: "System"
    property string value: "Unavailable"
    // Kept for callers that still pass one; rows are monochrome now.
    property color accent: Theme.surfaceVariantText

    implicitHeight: Math.max(labelText.implicitHeight, valueText.implicitHeight) + 2

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space3

        Text {
            id: labelText
            Layout.preferredWidth: 56
            text: root.label
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
        Text {
            id: valueText
            Layout.fillWidth: true
            text: root.value || "Unavailable"
            color: Theme.surfaceText
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
        }
    }
}
