import QtQuick
import QtQuick.Shapes
import "../core"

// Circular meter, Quiet style: a thin neutral track with a rounded arc that
// starts at 12 o'clock and runs clockwise. Children are centred inside the
// ring (usually the reading). The ring keeps a square shape inside any box.
Item {
    id: root

    property real value: 0
    property color accent: Theme.surfaceText
    property color trackColor: Theme.track
    property real thickness: Math.max(3, Math.round(diameter * 0.085))
    default property alias content: centre.data

    readonly property real diameter: Math.max(0, Math.min(width, height))
    property real shownValue: Number.isFinite(value) ? Math.max(0, Math.min(1, value)) : 0

    implicitWidth: 56
    implicitHeight: 56

    Behavior on shownValue {
        NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
    }

    Shape {
        id: ring

        readonly property real radius: Math.max(0, (width - root.thickness) / 2)

        anchors.centerIn: parent
        width: root.diameter
        height: root.diameter
        preferredRendererType: Shape.CurveRenderer
        antialiasing: true

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.trackColor
            strokeWidth: root.thickness
            capStyle: ShapePath.FlatCap

            PathAngleArc {
                centerX: ring.width / 2
                centerY: ring.height / 2
                radiusX: ring.radius
                radiusY: ring.radius
                startAngle: 0
                sweepAngle: 360
            }
        }

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.shownValue > 0.002 ? root.accent : "transparent"
            strokeWidth: root.thickness
            capStyle: ShapePath.RoundCap

            PathAngleArc {
                centerX: ring.width / 2
                centerY: ring.height / 2
                radiusX: ring.radius
                radiusY: ring.radius
                startAngle: -90
                sweepAngle: 359.9 * root.shownValue
            }
        }
    }

    Item {
        id: centre
        anchors.centerIn: parent
        width: Math.max(0, root.diameter - root.thickness * 2)
        height: width
    }

    Behavior on accent { ColorAnimation { duration: Animations.fast } }
}
