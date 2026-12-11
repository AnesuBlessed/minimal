import QtQuick
import QtQuick.Layouts
import "../core"

// A small labelled reading (icon, caption, value, optional detail) as used
// in a row on the Battery and Power pages. Fills its share of a RowLayout.
Rectangle {
    id: reading
    property string label: ""
    property string value: ""
    property string detail: ""
    property string icon: ""
    property color valueColor: Theme.surfaceText
    Layout.fillWidth: true
    Layout.preferredWidth: 1
    Layout.preferredHeight: column.implicitHeight + Theme.space3 * 2
    radius: Theme.radiusMedium
    color: Theme.fillSubtle
    Accessible.role: Accessible.StaticText
    Accessible.name: label + ": " + value + (detail ? ", " + detail : "")

    ColumnLayout {
        id: column
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space1 + 2
            Text {
                text: reading.icon
                color: Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall - 2, true)
            }
            Kicker {
                Layout.fillWidth: true
                text: reading.label
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space1 + 2
            Text {
                Layout.alignment: Qt.AlignBaseline
                text: reading.value
                color: reading.valueColor
                // Jost keeps unit case ("Wh", "4h 20m"); Bebas has no lowercase.
                font.family: Typefaces.softMedium
                font.weight: Font.Medium
                font.pixelSize: Config.island.expandedPixelSize(Theme.textBody + 3, false)
            }
            Text {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignBaseline
                visible: reading.detail.length > 0
                text: reading.detail
                color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            }
        }
    }
}
