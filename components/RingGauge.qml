import QtQuick
import QtQuick.Shapes
import "../core"

// Usage dial, Quiet style. A 270° arc open at the bottom, read clockwise
// from 7 o'clock to 5 o'clock:
//   track     a neutral round-capped groove; the stretch past alertAt is
//             tinted, so the reader sees where "too full" begins
//   value     a round-capped arc that brightens towards its head, so the
//             level reads at a glance even in a small ring
//   tone      follows the level by default: neutral, then warning at
//             warnAt, then error at alertAt. Set `accent` to override.
//   gap       an optional icon sits in the opening at the bottom
// Children are centred inside the ring (usually the reading). Nothing here
// animates on its own: the arc moves only when the value changes.
Item {
    id: root

    property real value: 0
    property real warnAt: 0.75
    property real alertAt: 0.9
    // A zone marker only makes sense for "more is worse" readings; battery
    // and other "more is better" rings switch it off.
    property bool showAlertZone: true
    readonly property color levelTone: shownTarget >= alertAt ? Theme.error
        : shownTarget >= warnAt ? Theme.warning : Theme.surfaceText
    property color accent: levelTone
    property color trackColor: Theme.track
    property string icon: ""
    property color iconColor: Theme.surfaceVariantText
    property real thickness: Math.max(3, Math.round(diameter * 0.09))
    default property alias content: centre.data

    readonly property real sweep: 270
    readonly property real startAngle: 135
    readonly property real diameter: Math.max(0, Math.min(width, height))
    readonly property real shownTarget: Number.isFinite(value)
        ? Math.max(0, Math.min(1, value)) : 0
    property real shownValue: shownTarget

    implicitWidth: 56
    implicitHeight: 56

    Behavior on shownValue {
        enabled: root.visible
        NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
    }

    Shape {
        id: ring

        readonly property real centre: width / 2
        // Mid-line radius of the stroke, plus its outer and inner edges.
        readonly property real radius: Math.max(0, (width - root.thickness) / 2)
        readonly property real outer: radius + root.thickness / 2
        readonly property real inner: Math.max(0, radius - root.thickness / 2)
        readonly property real cap: root.thickness / 2
        readonly property real valueSweep: Math.max(0.01, root.sweep * root.shownValue)
        readonly property real headAngle: root.startAngle + valueSweep
        readonly property real headRadians: headAngle * Math.PI / 180
        readonly property real tailRadians: root.startAngle * Math.PI / 180
        // Conical gradient positions run counter-clockwise from the seam,
        // which sits in the opening at 6 o'clock: the tail of the arc is at
        // 0.875 and a full arc's head at 0.125.
        readonly property real headStop: (315 - 270 * root.shownValue) / 360

        anchors.centerIn: parent
        width: root.diameter
        height: root.diameter
        preferredRendererType: Shape.CurveRenderer
        antialiasing: true

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.trackColor
            strokeWidth: root.thickness
            capStyle: ShapePath.RoundCap

            PathAngleArc {
                centerX: ring.centre
                centerY: ring.centre
                radiusX: ring.radius
                radiusY: ring.radius
                startAngle: root.startAngle
                sweepAngle: root.sweep
            }
        }

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.showAlertZone && root.alertAt < 1
                ? Qt.alpha(Theme.error, Theme.dark ? 0.26 : 0.22) : "transparent"
            strokeWidth: root.thickness
            capStyle: ShapePath.RoundCap

            PathAngleArc {
                centerX: ring.centre
                centerY: ring.centre
                radiusX: ring.radius
                radiusY: ring.radius
                startAngle: root.startAngle + root.sweep * Math.max(0, Math.min(1, root.alertAt))
                sweepAngle: root.sweep * (1 - Math.max(0, Math.min(1, root.alertAt)))
            }
        }

        // The value arc is a filled band (outer edge, round head, inner edge,
        // round tail) so it can carry a gradient along its length.
        ShapePath {
            strokeColor: "transparent"
            strokeWidth: 0
            fillColor: root.shownValue > 0.002 ? root.accent : "transparent"
            fillGradient: root.shownValue > 0.002 ? valueGradient : null

            PathAngleArc {
                centerX: ring.centre
                centerY: ring.centre
                radiusX: ring.outer
                radiusY: ring.outer
                startAngle: root.startAngle
                sweepAngle: ring.valueSweep
                moveToStart: true
            }
            PathArc {
                x: ring.centre + ring.inner * Math.cos(ring.headRadians)
                y: ring.centre + ring.inner * Math.sin(ring.headRadians)
                radiusX: ring.cap
                radiusY: ring.cap
                direction: PathArc.Clockwise
            }
            PathAngleArc {
                centerX: ring.centre
                centerY: ring.centre
                radiusX: ring.inner
                radiusY: ring.inner
                startAngle: ring.headAngle
                sweepAngle: -ring.valueSweep
                moveToStart: false
            }
            PathArc {
                x: ring.centre + ring.outer * Math.cos(ring.tailRadians)
                y: ring.centre + ring.outer * Math.sin(ring.tailRadians)
                radiusX: ring.cap
                radiusY: ring.cap
                direction: PathArc.Clockwise
            }
        }

        ConicalGradient {
            id: valueGradient
            centerX: ring.centre
            centerY: ring.centre
            angle: 270
            GradientStop { position: 0; color: root.accent }
            GradientStop { position: Math.max(0, Math.min(0.875, ring.headStop)); color: root.accent }
            GradientStop { position: 0.875; color: Qt.alpha(root.accent, 0.38) }
            GradientStop { position: 1; color: Qt.alpha(root.accent, 0.38) }
        }
    }

    Item {
        id: centre
        anchors.centerIn: parent
        width: Math.max(0, root.diameter - root.thickness * 2)
        height: width
    }

    Text {
        id: gapIcon
        visible: root.icon.length > 0 && root.diameter >= 40
        anchors.horizontalCenter: parent.horizontalCenter
        // Centred in the opening between the two arc ends.
        y: (root.height + root.diameter) / 2 - height
            - Math.max(0, root.diameter * 0.02)
        text: root.icon
        color: root.iconColor
        font.family: Icons.family
        font.pixelSize: Math.max(9, Math.round(root.diameter * 0.17))
    }

    Behavior on accent { ColorAnimation { duration: Animations.fast } }
}
