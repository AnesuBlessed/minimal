import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../core"
import "../services"

// Full-screen power menu. The layer namespace `zenith:power` is blurred by
// Hyprland (hypr/rules.lua), so the desktop melts into a soft frosted glass
// behind one row of keys (panels/SessionPage.qml). Super+Escape, the
// Island's power icon and `qs ipc call session-page toggle` all open it.
PanelWindow {
    id: overlay

    readonly property var monitor: Hyprland.monitorFor(screen)
    readonly property bool presentationTarget: HyprlandService.shouldPresentOn(monitor)
    property bool open: false
    property real reveal: open ? 1 : 0

    function show(): void {
        if (presentationTarget)
            open = true
    }

    function hide(): void {
        open = false
    }

    onOpenChanged: if (open) page.reset()

    Behavior on reveal {
        NumberAnimation {
            duration: overlay.open ? 420 : 200
            easing.type: overlay.open ? Easing.OutCubic : Easing.InCubic
        }
    }

    visible: open || reveal > 0.002
    color: "transparent"
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "zenith:power"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Connections {
        target: ShellActions
        function onSessionToggleRequested(): void {
            if (overlay.open)
                overlay.hide()
            else
                overlay.show()
        }
        function onSessionOpenRequested(): void {
            overlay.show()
        }
        function onSessionCloseRequested(): void {
            overlay.hide()
        }
    }

    // A failed action reopens the menu so its error is not lost.
    Connections {
        target: SessionService
        function onActionFailed(action, message): void {
            overlay.show()
        }
    }

    // Tint over the compositor blur. Without blur (solid material, or the
    // hardware profile turned it off) the tint carries the whole effect.
    Rectangle {
        anchors.fill: parent
        opacity: overlay.reveal
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.alpha("#06060a", SurfaceMaterial.glass ? 0.34 : 0.80)
            }
            GradientStop {
                position: 1
                color: Qt.alpha("#06060a", SurfaceMaterial.glass ? 0.52 : 0.90)
            }
        }
    }

    // A click on the backdrop closes; clicks on the keys stop there.
    MouseArea {
        anchors.fill: parent
        onClicked: overlay.hide()
    }

    SessionPage {
        id: page
        anchors.fill: parent
        reveal: overlay.reveal
        visible: overlay.visible
        focus: overlay.open
        enabled: overlay.open
        scale: 0.96 + overlay.reveal * 0.04
        onDismissRequested: overlay.hide()

        Keys.onEscapePressed: event => {
            if (!page.cancelConfirmation())
                overlay.hide()
            event.accepted = true
        }

        // Keys sit above the backdrop's close area.
        MouseArea {
            anchors.centerIn: parent
            width: Math.min(parent.width, 720)
            height: 220
            z: -1
        }
    }
}
