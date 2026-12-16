import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"

// One weather reading as a small poster card: a tracked caps label with its
// icon, the figure in Bebas Neue with its unit in Jost, an optional soft
// note on the right of the figure and an optional level track underneath.
Rectangle {
    id: root

    property string label: ""
    property string value: ""
    property string unit: ""
    property string detail: ""
    property string icon: ""
    property real iconRotation: 0
    // 0..1 fills the track under the figure; below 0 hides it.
    property real level: -1
    // Kept for callers that still pass one; Quiet metrics are monochrome.
    property color accent: Theme.surfaceVariantText

    implicitHeight: column.implicitHeight + Theme.space2 * 2
    radius: Theme.radiusLarge
    color: Theme.fillSubtle
    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: Theme.hairline
    Accessible.role: Accessible.StaticText
    Accessible.name: label + " " + value + (unit.length ? " " + unit : "")
        + (detail.length ? ", " + detail : "")

    ColumnLayout {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Theme.space2
        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space1
            Kicker {
                Layout.fillWidth: true
                text: root.label
            }
            Text {
                text: root.icon
                rotation: root.iconRotation
                color: Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption + 2, true)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            Text {
                Layout.alignment: Qt.AlignBaseline
                text: root.value
                color: Theme.surfaceText
                font.family: Typefaces.numeral
                font.pixelSize: Config.island.expandedPixelSize(27, false)
                font.features: { "tnum": 1 }
            }
            Text {
                Layout.alignment: Qt.AlignBaseline
                visible: root.unit.length > 0
                text: root.unit
                color: Theme.surfaceVariantText
                font.family: Typefaces.softMedium
                font.weight: Font.Medium
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
            }
            Text {
                Layout.alignment: Qt.AlignBaseline
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                visible: root.detail.length > 0
                text: root.detail
                elide: Text.ElideRight
                color: Theme.surfaceVariantText
                font.family: Typefaces.soft
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.topMargin: 2
            Layout.preferredHeight: 3
            visible: root.level >= 0
            radius: 1.5
            color: Theme.track
            Rectangle {
                width: Math.max(parent.height, parent.width * Math.max(0, Math.min(1, root.level)))
                height: parent.height
                radius: parent.radius
                color: Qt.alpha(Theme.surfaceText, 0.75)
            }
        }
    }
}
