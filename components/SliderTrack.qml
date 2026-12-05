import QtQuick
import "../core"

// Shared look for every slider in the shell. It only draws; the owning
// control handles input and passes its state in.
//   idle     a slim capsule with a soft gradient fill and a small white knob
//   hovered  the capsule thickens and the knob grows
//   pressed  the knob gets a halo, and a value bubble rises above it
Item {
    id: root

    property real position: 0
    property color accent: Theme.primary
    property bool hovered: false
    property bool pressed: false
    property bool focused: false
    property bool showKnob: true
    // Shown in the bubble while pressed; leave empty for no bubble.
    property string valueText: ""

    readonly property bool engaged: hovered || pressed || focused
    readonly property real clamped: Math.max(0, Math.min(1,
        Number.isFinite(position) ? position : 0))
    readonly property real knobSize: pressed ? 18 : engaged ? 16 : 13
    readonly property real knobCentre: knobSize / 2
        + clamped * Math.max(0, width - knobSize)

    implicitWidth: 160
    implicitHeight: 24

    Rectangle {
        id: track
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: root.engaged ? 8 : 5
        radius: height / 2
        color: Theme.track

        Behavior on height {
            NumberAnimation { duration: Animations.fast; easing.type: Animations.emphasizedEase }
        }

        Rectangle {
            id: fill
            height: parent.height
            radius: parent.radius
            width: root.clamped <= 0 && !root.showKnob ? 0
                : Math.max(height, Math.min(parent.width, root.knobCentre
                    + (root.showKnob ? 0 : root.knobSize / 2)))
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Qt.alpha(root.accent, 0.55) }
                GradientStop { position: 1; color: root.accent }
            }

            Behavior on width {
                enabled: !root.pressed
                NumberAnimation { duration: Animations.fast; easing.type: Animations.standardEase }
            }
        }
    }

    Item {
        id: knobBox
        visible: root.showKnob
        width: root.knobSize
        height: root.knobSize
        x: root.knobCentre - width / 2
        anchors.verticalCenter: parent.verticalCenter

        Behavior on x {
            enabled: !root.pressed
            NumberAnimation { duration: Animations.fast; easing.type: Animations.standardEase }
        }

        // Halo while held or focused by keyboard.
        Rectangle {
            anchors.centerIn: parent
            width: parent.width + (root.pressed ? 12 : root.focused ? 8 : 0)
            height: width
            radius: width / 2
            color: Qt.alpha(root.accent, root.pressed ? 0.22 : root.focused ? 0.16 : 0)

            Behavior on width { NumberAnimation { duration: Animations.fast } }
            Behavior on color { ColorAnimation { duration: Animations.fast } }
        }

        // Soft shadow.
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 1
            width: parent.width + 2
            height: width
            radius: width / 2
            color: Qt.rgba(0, 0, 0, Theme.dark ? 0.35 : 0.18)
        }

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: "#fbfbfc"
            border.width: 1
            border.color: Qt.rgba(0, 0, 0, 0.08)
        }

        Behavior on width {
            NumberAnimation { duration: Animations.fast; easing.type: Animations.emphasizedEase }
        }
        Behavior on height {
            NumberAnimation { duration: Animations.fast; easing.type: Animations.emphasizedEase }
        }
    }

    // Value bubble.
    Rectangle {
        id: bubble
        readonly property bool shown: root.pressed && root.valueText.length > 0
        z: 10
        width: bubbleText.implicitWidth + 12
        height: bubbleText.implicitHeight + 6
        radius: height / 2
        x: Math.max(-4, Math.min(root.width - width + 4, root.knobCentre - width / 2))
        y: track.y - height - (shown ? 10 : 4)
        opacity: shown ? 1 : 0
        scale: shown ? 1 : 0.85
        color: Theme.surfaceText
        visible: opacity > 0

        Text {
            id: bubbleText
            anchors.centerIn: parent
            text: root.valueText
            color: Theme.surface
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }

        Behavior on opacity { NumberAnimation { duration: Animations.fast } }
        Behavior on scale { NumberAnimation { duration: Animations.fast; easing.type: Animations.emphasizedEase } }
        Behavior on y { NumberAnimation { duration: Animations.fast; easing.type: Animations.emphasizedEase } }
    }
}
