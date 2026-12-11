import Quickshell
import Quickshell.Io
import QtQuick
import "theme"

// The wallpaper picker's windows, one per screen, built only while `open`.
//
// The desktop shell hosts this directly (shell.qml), toggled by
// `minimal-native ctl toggle picker` through the shell socket: no second Quickshell
// process, so no ~300 ms cold start and no second copy of Qt in memory. The
// standalone picker/shell.qml uses the same host as a fallback for when the
// desktop shell is not running.
//
// One layout, always: shell-floating. No layout setting, no swapping.
Scope {
    id: root

    property bool open: false
    signal closed()

    // The checkout root. Standalone, Quickshell's root is the picker
    // directory; inside the desktop shell it is the checkout itself.
    readonly property string repoRoot: {
        const env = Quickshell.env("MINIMAL_ROOT")
        if (env)
            return env
        const dir = String(Quickshell.shellDir).replace(/\/+$/, "")
        return dir.endsWith("/picker") ? dir.slice(0, -7) : dir
    }

    function toggle(): void {
        root.open = !root.open
    }

    onOpenChanged: {
        if (!open) {
            root.closed()
            // The layout is gone; hand its JavaScript heap back too.
            Qt.callLater(gc)
        }
    }

    // The layout closes through Zn (Esc, or after applying a wallpaper).
    // Zn is created on first open, not at shell start-up.
    Connections {
        target: root.open ? Zn : null
        function onCloseRequested(): void {
            root.open = false
        }
    }

    Variants {
        model: Quickshell.screens

        delegate: Loader {
            id: layoutLoader
            required property var modelData
            active: root.open
            asynchronous: false
            source: "layouts/shell-floating.qml"

            onStatusChanged: {
                if (status === Loader.Error)
                    console.warn("Minimal picker: layout failed to load")
            }

            onLoaded: {
                if (item && item.screen !== undefined)
                    item.screen = modelData
            }
        }
    }
}
