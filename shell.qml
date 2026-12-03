import Quickshell
import Quickshell.Io
import QtQuick
import "core"
import "island"
import "services"

ShellRoot {
    Component.onCompleted: {
        ShellState.start()
        WallpaperService.refresh()
        WallpaperService.bootstrap(false)
        displayAutostart.running = true
    }

    // Optional single-output restore is guarded and runs at most once per
    // Hyprland session, including across shell restarts.
    Process {
        id: displayAutostart
        command: [Quickshell.shellDir + "/scripts/display-autostart.sh"]
    }

    Variants {
        model: Quickshell.screens

        IslandHost {
            required property var modelData
            screen: modelData
        }
    }
}
