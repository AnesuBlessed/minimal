import QtQuick
import "../core"

Rectangle {
    id: root

    property bool active: false
    property int dotSize: 8

    width: dotSize
    height: dotSize
    radius: dotSize / 2
    color: Theme.recording
    opacity: 1

    SequentialAnimation {
        id: pulse
        running: root.active && root.visible && !Config.appearance.reducedMotion
        loops: Animation.Infinite

        NumberAnimation {
            target: root
            property: "opacity"
            from: 1
            to: 0.76
            duration: 680
            easing.type: Easing.InOutSine
        }
        NumberAnimation {
            target: root
            property: "opacity"
            from: 0.76
            to: 1
            duration: 680
            easing.type: Easing.InOutSine
        }

        onRunningChanged: {
            if (!running)
                root.opacity = 1
        }
    }
}
