import QtQuick
import QtQuick.Layouts
import "../core"

// One usage reading as a horizontal bar, Quiet style. A track fills the
// width and the level fills it from the left, with the percentage at the
// leading edge and the label + detail below. The fill tone follows the
// level (neutral, warning at 75%, error at 90%) so a filling disk is
// noticed before it is full.
ColumnLayout {
    id: root

    property string label: ""
    property string icon: ""
    property bool available: true
    property real level: 0
    property string detail: ""
    property real barHeight: 6
    // Forces the error tone for a reason the level cannot show (a hot GPU).
    property bool alert: false

    readonly property int percent: Math.round(Math.max(0, Math.min(1,
        Number.isFinite(level) ? level : 0)) * 100)
    readonly property color tone: !available ? Theme.surfaceVariantText
        : alert ? Theme.error : bar.levelTone

    spacing: Theme.space1
    Accessible.role: Accessible.StaticText
    Accessible.name: label + ": " + (available ? percent + "%" : "Unavailable")
        + (detail ? ", " + detail : "")

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.space2

        // Icon on the left, aligned with the bar.
        Text {
            visible: root.icon.length > 0
            Layout.alignment: Qt.AlignVCenter
            text: root.icon
            color: root.available
                ? (root.alert || root.percent >= 75 ? root.tone : Theme.surfaceVariantText)
                : Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Math.max(11, root.barHeight * 2.2)
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1

            // The bar itself, with the percentage at the leading edge.
            Item {
                id: bar
                Layout.fillWidth: true
                Layout.preferredHeight: root.barHeight + 4
                readonly property real trackHeight: root.barHeight
                readonly property real levelTone: root.percent >= 90 ? Theme.error
                    : root.percent >= 75 ? Theme.warning : Theme.surfaceText

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: root.barHeight
                    radius: height / 2
                    color: Theme.track
                }

                Rectangle {
                    id: fill
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    width: parent.width * Math.max(0, Math.min(1, root.level))
                    height: root.barHeight
                    radius: height / 2
                    color: root.tone

                    Behavior on width {
                        NumberAnimation { duration: Animations.fast; easing.type: Animations.emphasizedEase }
                    }
                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                // Percentage at the leading edge of the fill.
                Text {
                    visible: root.available && fill.width > 18
                    anchors.verticalCenter: parent.verticalCenter
                    x: fill.width + Theme.space2
                    text: root.percent + "%"
                    color: root.tone
                    font.family: Typefaces.numeral
                    font.pixelSize: Math.max(9, Math.round(root.barHeight * 1.4))
                    font.letterSpacing: 0.3
                    font.features: { "tnum": 1 }
                }
            }

            Text {
                Layout.fillWidth: true
                visible: root.label.length > 0
                text: root.label
                color: Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, true)
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                visible: root.detail.length > 0
                text: root.detail
                color: Qt.alpha(Theme.surfaceVariantText, 0.85)
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textMicro, false)
                font.features: { "tnum": 1 }
                elide: Text.ElideRight
            }
        }
    }
}
