import QtQuick
import QtQuick.Layouts
import "../core"

// One usage reading for the Dashboard and the System page: a RingGauge
// with the figure inside (a tall numeral with a small unit), an icon in the
// ring's opening, then the label and an optional detail line below. The
// ring and figure share a tone that follows the level (neutral, warning at
// 75%, error at 90%) so a filling disk is noticed before it is full.
ColumnLayout {
    id: root

    property string label: ""
    property string icon: ""
    property bool available: true
    property real level: 0
    property string detail: ""
    property real figureSize: 22
    property real maximumRingSize: 84
    property real minimumRingSize: 40
    // Forces the error tone for a reason the level cannot show (a hot GPU).
    property bool alert: false
    property color traceColor: Theme.surfaceText

    readonly property int percent: Math.round(Math.max(0, Math.min(1,
        Number.isFinite(level) ? level : 0)) * 100)
    readonly property color tone: !available ? Theme.surfaceVariantText
        : alert ? Theme.error : ring.levelTone

    spacing: 2
    Accessible.role: Accessible.StaticText
    Accessible.name: label + ": " + (available ? percent + "%" : "Unavailable")
        + (detail ? ", " + detail : "")

    RingGauge {
        id: ring
        objectName: "usage-ring"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.maximumHeight: root.maximumRingSize
        Layout.minimumHeight: root.minimumRingSize
        Layout.alignment: Qt.AlignHCenter
        value: root.available ? root.level : 0
        accent: !root.available || root.alert || shownTarget >= warnAt
            ? root.tone : root.traceColor
        icon: root.icon
        iconColor: root.available && (root.alert || root.percent >= ring.warnAt * 100)
            ? root.tone : Theme.surfaceVariantText

        Row {
            anchors.centerIn: parent
            // The numeral's cap height, not its line box, is what reads as
            // centred; nudge up slightly so the opening below stays clear.
            anchors.verticalCenterOffset: -Math.round(ring.diameter * 0.03)
            spacing: 1

            Text {
                id: figure
                text: root.available ? String(root.percent) : "—"
                color: root.tone
                font.family: Typefaces.numeral
                font.pixelSize: Config.island.expandedPixelSize(
                    Math.min(root.figureSize, Math.max(12, ring.diameter * 0.33)), false)
                font.letterSpacing: 0.4
                font.features: { "tnum": 1 }
            }
            Text {
                visible: root.available
                anchors.baseline: figure.baseline
                text: "%"
                color: Qt.alpha(root.tone, 0.72)
                font.family: Typefaces.softMedium
                font.weight: Font.Medium
                font.pixelSize: Math.max(8, Math.round(figure.font.pixelSize * 0.42))
            }
        }
    }

    Kicker {
        Layout.fillWidth: true
        text: root.label
        color: Theme.surfaceText
        horizontalAlignment: Text.AlignHCenter
    }

    Text {
        Layout.fillWidth: true
        visible: root.detail.length > 0
        text: root.detail
        color: Qt.alpha(Theme.surfaceVariantText, 0.85)
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        // Shrinks a little before eliding, so "2.6 GB / 3.6 GB" stays whole
        // at large text sizes.
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Math.max(8, font.pixelSize - 3)
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        font.features: { "tnum": 1 }
    }
}
