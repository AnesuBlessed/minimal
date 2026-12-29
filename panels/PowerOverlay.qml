import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import "../core"
import "../picker/images"
import "../services"

// Full-screen power menu. Like the lock screen, it shows the wallpaper
// itself behind one row of keys (panels/SessionPage.qml): sharp, under the
// lock's dark glass tint and vignette, with the windows hidden. While the
// wallpaper decodes (the first opening) or when there is none, the layer
// namespace `minimal:power` is blurred by Hyprland (hypr/rules.lua), so the
// desktop melts into frosted glass instead. Super+Escape, the Island's power
// icon and `qs ipc call session-page toggle` all open it.
PanelWindow {
    id: overlay

    readonly property var monitor: Hyprland.monitorFor(screen)
    readonly property bool presentationTarget: HyprlandService.shouldPresentOn(monitor, screen)
    property bool open: false
    property real reveal: open ? 1 : 0
    readonly property bool wallpaperShown: wallpaper.status === Image.Ready
    readonly property real pixelRatio: screen && screen.devicePixelRatio > 0 ? screen.devicePixelRatio : 1

    function show(): void {
        if (!presentationTarget || open)
            return
        // A reopen during the exit fade reuses the same page. Disarm
        // any confirmation as we would on a fresh open.
        if (visible)
            actions.item?.reset()
        open = true
    }

    function hide(): void {
        open = false
    }

    Behavior on reveal {
        NumberAnimation {
            duration: Config.appearance.reducedMotion ? 0 : overlay.open ? 420 : 200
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
    WlrLayershell.namespace: "minimal:power"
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

    // Read the published still on demand. Video wallpapers have a PNG here,
    // while currentWallpaper itself points at an unplayable movie for Image.
    FileView {
        id: stillPath
        property int revision: 0
        path: overlay.visible ? WallpaperService.stateHome + "/minimal/current_wallpaper_image" : ""
        preload: true
        watchChanges: overlay.visible
        onFileChanged: {
            revision++
            reload()
        }
        printErrors: false
    }

    // The wallpaper, as on the lock screen: cropped to fill the screen the
    // way awww shows it, decoded at screen size rather than the file's own
    // (a 4K image would be four times the memory). It covers the windows
    // completely, so nothing behind it can be read.
    Image {
        id: wallpaper
        objectName: "power-wallpaper"
        anchors.fill: parent
        // Release the screen-sized texture after the fade. Do not decode
        // wallpaper changes behind a closed menu or retain them in Qt's cache.
        source: overlay.visible && width > 0 && height > 0
            ? ManagedImages.publishedStill(stillPath.text().trim(), stillPath.revision) : ""
        cache: false
        sourceSize: Qt.size(Math.ceil(overlay.width * overlay.pixelRatio),
            Math.ceil(overlay.height * overlay.pixelRatio))
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        smooth: true
        opacity: overlay.wallpaperShown ? overlay.reveal : 0
        visible: opacity > 0.002
    }

    // Tint. Over the wallpaper it is the lock's dark glass (the picture keeps
    // its colour, the keys stay readable). Over the compositor blur (no
    // wallpaper yet) it is lighter; without blur (battery saver, or the
    // hardware profile turned it off) it must hide the windows behind
    // completely, or their text would be readable through it.
    Rectangle {
        objectName: "power-tint"
        anchors.fill: parent
        opacity: overlay.reveal
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.alpha(overlay.wallpaperShown ? "#0a0a10" : "#06060a",
                    overlay.wallpaperShown ? 0.42
                    : !SurfaceMaterial.backdropBlur ? SurfaceMaterial.unblurredOpacity
                    : SurfaceMaterial.glass ? 0.34 : 0.80)
            }
            GradientStop {
                position: 1
                color: Qt.alpha(overlay.wallpaperShown ? "#0a0a10" : "#06060a",
                    overlay.wallpaperShown ? 0.62
                    : !SurfaceMaterial.backdropBlur ? SurfaceMaterial.unblurredOpacity
                    : SurfaceMaterial.glass ? 0.52 : 0.90)
            }
        }
    }

    // The lock's soft vignette: the corners about 16% darker than the
    // centre, where the keys are.
    Shape {
        anchors.fill: parent
        visible: overlay.wallpaperShown
        opacity: overlay.reveal
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: overlay.width / 2
                centerY: overlay.height / 2
                centerRadius: Math.hypot(overlay.width, overlay.height) / 2
                focalX: centerX
                focalY: centerY
                GradientStop { position: 0; color: "transparent" }
                GradientStop { position: 0.55; color: Qt.alpha("#000000", 0.05) }
                GradientStop { position: 1; color: Qt.alpha("#000000", 0.18) }
            }
            startX: 0
            startY: 0
            PathLine { x: overlay.width; y: 0 }
            PathLine { x: overlay.width; y: overlay.height }
            PathLine { x: 0; y: overlay.height }
            PathLine { x: 0; y: 0 }
        }
    }

    // A click on the backdrop closes; clicks on the keys stop there.
    MouseArea {
        anchors.fill: parent
        onClicked: overlay.hide()
    }

    // Keep the actions and keyboard focus through the exit fade. Only
    // the window handling IPC needs to exist between uses.
    Loader {
        id: actions
        active: overlay.visible
        focus: overlay.open
        anchors.fill: parent
        onLoaded: item.reset()
        sourceComponent: SessionPage {
            id: page
            anchors.fill: parent
            reveal: overlay.reveal
            focus: overlay.open
            enabled: overlay.open
            scale: 0.96 + overlay.reveal * 0.04
            onDismissRequested: overlay.hide()

            Keys.onEscapePressed: event => {
                if (!page.cancelConfirmation())
                    overlay.hide()
                event.accepted = true
            }
        }
    }
}
