import Quickshell
import Quickshell.Io
import QtQuick
import "theme"

// The wallpaper picker's windows, one per screen, built only while `open`.
//
// The desktop shell hosts this directly (shell.qml), toggled by
// `minimal-ctl toggle picker` through the shell socket: no second Quickshell
// process, so no ~300 ms cold start and no second copy of Qt in memory. The
// standalone picker/shell.qml uses the same host as a fallback for when the
// desktop shell is not running.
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
    property string activeLayout: "shell-floating.qml"

    function toggle(): void {
        root.open = !root.open
    }

    onOpenChanged: {
        if (!open) {
            root.closed()
            // The layouts are gone; hand their JavaScript heap back too.
            Qt.callLater(gc)
        }
    }

    // The layouts close through Zn (Esc, or after applying a wallpaper).
    // Zn is created on first open, not at shell start-up.
    Connections {
        target: root.open ? Zn : null
        function onCloseRequested(): void {
            root.open = false
        }
    }

    FileView {
        id: configFile
        path: root.repoRoot + "/picker/config.json"
        watchChanges: true
        blockLoading: true
        preload: true
        printErrors: false
        onLoaded: root.readConfig(text())
        onFileChanged: reload()
    }

    function readConfig(raw: string): void {
        try {
            const parsed = JSON.parse(raw)
            if (parsed.active_layout)
                root.activeLayout = parsed.active_layout
        } catch (error) {
            console.warn("Minimal picker: config unreadable:", error)
        }
    }

    Variants {
        model: Quickshell.screens

        delegate: Loader {
            id: layoutLoader
            required property var modelData
            active: root.open
            asynchronous: false
            // Bound, not set-once: rewriting config.json's active_layout
            // (Settings → Wallpaper → Picker layout, or by hand) swaps the
            // layout live on every monitor.
            source: "layouts/" + root.activeLayout

            onStatusChanged: {
                if (status === Loader.Error)
                    console.warn("Minimal picker: layout failed to load:",
                        root.activeLayout)
            }

            onLoaded: {
                if (item && item.screen !== undefined)
                    item.screen = modelData
            }
        }
    }
}
