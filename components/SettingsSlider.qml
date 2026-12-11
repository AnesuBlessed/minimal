import QtQuick
import "../core"

Item {
    id: root

    property real from: 0
    property real to: 100
    property real value: 0
    property real stepSize: 1
    property bool available: true
    property string accessibleName: "Setting"
    property bool applyOnRelease: false
    // Text for the drag bubble; owners override it to add units.
    property string valueText: {
        const decimals = stepSize < 1 ? Math.min(2, String(stepSize).split(".")[1]?.length || 1) : 0
        return visualValue.toFixed(decimals)
    }
    signal adjusted(real value)

    readonly property real range: Math.max(0.0001, to - from)
    readonly property real visualValue: dragArea.dragging
        ? dragArea.pendingValue : value
    readonly property real position: Math.max(0, Math.min(1,
        (visualValue - from) / range))

    activeFocusOnTab: available
    Accessible.role: Accessible.Slider
    Accessible.name: accessibleName
    Accessible.description: (available ? "Use left and right arrows. " : "Unavailable. ")
        + "Value " + value + ", range " + from + " to " + to
    Accessible.onIncreaseAction: if (available) adjusted(Math.min(to, value + stepSize))
    Accessible.onDecreaseAction: if (available) adjusted(Math.max(from, value - stepSize))
    implicitHeight: 24
    opacity: available ? 1 : 0.38

    Keys.onPressed: event => {
        if (!available)
            return
        if (event.key === Qt.Key_Left)
            adjusted(Math.max(from, value - stepSize))
        else if (event.key === Qt.Key_Right)
            adjusted(Math.min(to, value + stepSize))
        else if (event.key === Qt.Key_Home)
            adjusted(from)
        else if (event.key === Qt.Key_End)
            adjusted(to)
        else
            return
        event.accepted = true
    }

    function valueAt(mouseX: real): real {
        // Match the knob's travel, which stops half a knob from each end.
        const inset = visual.knobSize / 2
        const normalized = Math.max(0, Math.min(1,
            (mouseX - inset) / Math.max(1, width - inset * 2)))
        const raw = from + normalized * range
        return Math.max(from, Math.min(to,
            Math.round(raw / stepSize) * stepSize))
    }

    SliderTrack {
        id: visual
        anchors.fill: parent
        position: root.position
        accent: Theme.surfaceText
        hovered: dragArea.containsMouse
        pressed: dragArea.dragging
        focused: root.activeFocus && !dragArea.dragging
        valueText: root.valueText
    }

    MouseArea {
        id: dragArea
        anchors.fill: parent
        enabled: root.available
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        property real dragStartGlobalX: 0
        property real dragStartValue: 0
        property real dragStartGlobalWidth: 1
        property bool dragging: false
        property real pendingValue: 0
        function globalX(mouseX, mouseY) {
            return root.mapToGlobal(mouseX, mouseY).x
        }
        function updateValue(mouseX, mouseY) {
            if (root.applyOnRelease) {
                pendingValue = root.valueAt(mouseX)
                return
            }
            const globalDelta = globalX(mouseX, mouseY) - dragStartGlobalX
            const raw = dragStartValue + globalDelta / dragStartGlobalWidth
                * root.range
            const next = Math.max(root.from, Math.min(root.to,
                Math.round(raw / root.stepSize) * root.stepSize))
            pendingValue = next
            if (!root.applyOnRelease)
                root.adjusted(next)
        }
        onPressed: mouse => {
            root.forceActiveFocus()
            if (!root.applyOnRelease) {
                dragStartGlobalX = globalX(mouse.x, mouse.y)
                dragStartGlobalWidth = Math.max(1, Math.abs(
                    root.mapToGlobal(root.width, 0).x
                    - root.mapToGlobal(0, 0).x))
            }
            dragStartValue = root.valueAt(mouse.x)
            pendingValue = dragStartValue
            dragging = true
            if (!root.applyOnRelease)
                root.adjusted(dragStartValue)
        }
        onPositionChanged: mouse => {
            if (dragArea.pressed)
                updateValue(mouse.x, mouse.y)
        }
        onReleased: {
            if (root.applyOnRelease)
                root.adjusted(pendingValue)
            dragging = false
        }
        onCanceled: dragging = false
    }
}
