import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../core"
import "../services"

// The area selector for screenshots, recordings, mark-up and copy-text
// (CaptureService.selecting). One per screen, drawn by the running shell, so
// it is there on the next frame after the key: no slurp process to start.
//
//   drag            select an area (release to capture)
//   click a window  that window
//   click elsewhere this whole screen
//   Enter / Space   the window under the pointer, else this screen
//   Esc / right     cancel
//
// The layer namespace `minimal:select` is neither blurred nor animated
// (hypr/rules.lua): it must leave the screen at once, before the capture.
PanelWindow {
    id: overlay

    readonly property bool active: CaptureService.selecting
    readonly property var monitor: Hyprland.monitorFor(screen)
    readonly property int workspaceId: monitor?.activeWorkspace?.id ?? -1
    // Keyboard on the screen in use only: one surface can hold it.
    readonly property bool keyboardTarget: CaptureService.selectionScreen === ""
        ? screen === Quickshell.screens[0]
        : monitor?.name === CaptureService.selectionScreen

    // Selection in this screen's own coordinates.
    property bool dragging: false
    property real startX: 0
    property real startY: 0
    property real pointerX: -1
    property real pointerY: -1
    readonly property bool pointerInside: pointerX >= 0 && pointerY >= 0
    readonly property rect dragRect: Qt.rect(Math.min(startX, pointerX), Math.min(startY, pointerY),
        Math.abs(pointerX - startX), Math.abs(pointerY - startY))
    readonly property bool dragValid: dragging && dragRect.width >= 4 && dragRect.height >= 4
    // Windows of this screen's workspace, topmost first: floating above
    // tiled, then the most recently focused.
    readonly property var windows: !active ? [] : CaptureService.selectionWindows
        .filter(window => window.workspace === workspaceId || window.pinned)
        .map(window => clipToScreen(window))
        .filter(window => window.width > 0 && window.height > 0)
        .sort((left, right) => (left.fullscreen !== right.fullscreen ? (left.fullscreen ? -1 : 1)
            : left.floating !== right.floating ? (left.floating ? -1 : 1) : left.focus - right.focus))
    readonly property var hoveredWindow: dragging || !pointerInside ? null
        : windows.find(window => pointerX >= window.x && pointerX < window.x + window.width
            && pointerY >= window.y && pointerY < window.y + window.height) || null
    // What a release, a click or Enter would capture now.
    readonly property rect target: dragValid ? dragRect
        : hoveredWindow ? Qt.rect(hoveredWindow.x, hoveredWindow.y, hoveredWindow.width, hoveredWindow.height)
        : Qt.rect(0, 0, width, height)
    readonly property bool targetIsScreen: !dragValid && !hoveredWindow

    function clipToScreen(window): var {
        const left = Math.max(0, window.x - screen.x)
        const top = Math.max(0, window.y - screen.y)
        const right = Math.min(screen.width, window.x - screen.x + window.width)
        const bottom = Math.min(screen.height, window.y - screen.y + window.height)
        return Object.assign({}, window, {
            x: left, y: top, width: right - left, height: bottom - top
        })
    }

    // "x,y WxH" in Hyprland's layout, as grim -g takes it.
    function geometryOf(area: rect): string {
        return Math.round(screen.x + area.x) + "," + Math.round(screen.y + area.y) + " "
            + Math.max(1, Math.round(area.width)) + "x" + Math.max(1, Math.round(area.height))
    }

    function capture(area: rect): void {
        CaptureService.finishSelection(geometryOf(area))
    }

    // Enter on the keyboard screen captures what is under the pointer,
    // which may be on another screen.
    onTargetChanged: if (active && pointerInside) CaptureService.selectionTarget = geometryOf(target)

    onActiveChanged: {
        dragging = false
        pointerX = -1
        pointerY = -1
    }

    visible: active
    color: "transparent"
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "minimal:select"
    WlrLayershell.keyboardFocus: active && keyboardTarget
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // Dimmed everywhere except the area that would be captured.
    readonly property color shade: Qt.rgba(0, 0, 0, 0.42)
    Rectangle {
        x: 0; y: 0; width: overlay.width; height: overlay.target.y
        color: overlay.shade
    }
    Rectangle {
        x: 0; y: overlay.target.y + overlay.target.height
        width: overlay.width; height: overlay.height - y
        color: overlay.shade
    }
    Rectangle {
        x: 0; y: overlay.target.y; width: overlay.target.x; height: overlay.target.height
        color: overlay.shade
    }
    Rectangle {
        x: overlay.target.x + overlay.target.width; y: overlay.target.y
        width: overlay.width - x; height: overlay.target.height
        color: overlay.shade
    }
    // The whole screen as the target is shown by a light veil instead.
    Rectangle {
        anchors.fill: parent
        visible: overlay.targetIsScreen
        color: Qt.rgba(0, 0, 0, overlay.pointerInside ? 0.16 : 0.32)
    }

    // Outline of the target, with corner marks.
    Rectangle {
        visible: !overlay.targetIsScreen
        x: overlay.target.x - 1
        y: overlay.target.y - 1
        width: overlay.target.width + 2
        height: overlay.target.height + 2
        color: "transparent"
        radius: overlay.dragValid ? 2 : Theme.radiusSmall
        border.width: 2
        border.color: Theme.primary
        Repeater {
            model: overlay.dragValid ? 4 : 0
            Rectangle {
                required property int index
                width: 10
                height: 10
                radius: 5
                color: Theme.primary
                border.width: 2
                border.color: Theme.primaryText
                x: (index % 2 === 0 ? 0 : parent.width) - width / 2
                y: (index < 2 ? 0 : parent.height) - height / 2
            }
        }
    }

    // Size of the target, beside its corner (inside when there is no room).
    Rectangle {
        id: sizeChip
        visible: overlay.pointerInside || overlay.dragging
        readonly property bool above: overlay.target.y >= height + 8
        x: Math.max(6, Math.min(overlay.width - width - 6, overlay.target.x))
        y: above ? overlay.target.y - height - 6
            : Math.min(overlay.height - height - 6, overlay.target.y + 6)
        width: sizeRow.implicitWidth + 16
        height: 24
        radius: 12
        color: Theme.surfaceContainerHigh
        border.width: 1
        border.color: Theme.hairline
        Row {
            id: sizeRow
            anchors.centerIn: parent
            spacing: 6
            Text {
                text: overlay.dragValid ? Icons.scan : overlay.hoveredWindow ? Icons.appWindow : Icons.monitor
                color: Theme.primary
                font.family: Icons.family
                font.pixelSize: 12
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                text: Math.round(overlay.target.width) + " × " + Math.round(overlay.target.height)
                    + (overlay.hoveredWindow && overlay.hoveredWindow.title
                        ? "  ·  " + overlay.hoveredWindow.title : "")
                elide: Text.ElideRight
                width: Math.min(implicitWidth, 320)
                color: Theme.surfaceText
                font.family: Config.appearance.monoFontFamily
                font.pixelSize: 11
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    // How to use it, on every screen; out of the way while dragging.
    Rectangle {
        id: hint
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 36
        opacity: overlay.dragging ? 0 : 1
        width: hintRow.implicitWidth + 28
        height: 40
        radius: 20
        color: Theme.surfaceContainerHigh
        border.width: 1
        border.color: Theme.hairline
        Behavior on opacity {
            NumberAnimation { duration: 120 }
        }
        Row {
            id: hintRow
            anchors.centerIn: parent
            spacing: 14
            Row {
                spacing: 7
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    text: CaptureService.selectionPurpose === "record" ? Icons.record
                        : CaptureService.selectionPurpose === "annotate" ? Icons.palette
                        : CaptureService.selectionPurpose === "ocr" ? Icons.scan : Icons.camera
                    color: CaptureService.selectionPurpose === "record" ? Theme.error : Theme.primary
                    font.family: Icons.family
                    font.pixelSize: 14
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    text: CaptureService.selectionTitle
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
            Rectangle {
                width: 1
                height: 16
                color: Theme.hairline
                anchors.verticalCenter: parent.verticalCenter
            }
            Repeater {
                model: [
                    { key: "Drag", label: "area" },
                    { key: "Click", label: "window or screen" },
                    { key: "Enter", label: "under pointer" },
                    { key: "Esc", label: "cancel" }
                ]
                Row {
                    required property var modelData
                    spacing: 5
                    anchors.verticalCenter: parent.verticalCenter
                    Rectangle {
                        width: keyText.implicitWidth + 10
                        height: 18
                        radius: 5
                        color: Theme.fillSubtle
                        border.width: 1
                        border.color: Theme.hairline
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            id: keyText
                            anchors.centerIn: parent
                            text: modelData.key
                            color: Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                    }
                    Text {
                        text: modelData.label
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: 11
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.CrossCursor
        onPositionChanged: mouse => {
            overlay.pointerX = mouse.x
            overlay.pointerY = mouse.y
            if (overlay.monitor?.name && CaptureService.selectionScreen !== overlay.monitor.name)
                CaptureService.selectionScreen = overlay.monitor.name
        }
        onExited: {
            if (!overlay.dragging) {
                overlay.pointerX = -1
                overlay.pointerY = -1
            }
        }
        onPressed: mouse => {
            if (mouse.button === Qt.RightButton) {
                CaptureService.cancelSelection()
                return
            }
            overlay.startX = mouse.x
            overlay.startY = mouse.y
            overlay.pointerX = mouse.x
            overlay.pointerY = mouse.y
            overlay.dragging = true
        }
        onReleased: mouse => {
            if (mouse.button !== Qt.LeftButton || !overlay.dragging)
                return
            overlay.pointerX = Math.max(0, Math.min(overlay.width, mouse.x))
            overlay.pointerY = Math.max(0, Math.min(overlay.height, mouse.y))
            const area = overlay.dragValid ? overlay.dragRect : null
            overlay.dragging = false
            overlay.capture(area || overlay.target)
        }
    }

    Item {
        anchors.fill: parent
        focus: overlay.active
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape) {
                CaptureService.cancelSelection()
                event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space) {
                CaptureService.finishSelection(CaptureService.selectionTarget
                    || overlay.geometryOf(overlay.target))
                event.accepted = true
            }
        }
    }
}
