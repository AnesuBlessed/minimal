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

    // Optional restore runs at startup and on debounced physical topology changes.
    Process {
        id: displayAutostart
        command: [Quickshell.shellDir + "/scripts/display-autostart.sh"]
    }
    Process {
        id: displayHotplugRestore
        command: [Quickshell.shellDir + "/scripts/display-autostart.sh", "--hotplug"]
    }
    Connections {
        target: HyprlandService
        function onDisplayHotplugged(): void { displayHotplugTimer.restart() }
    }
    Timer {
        id: displayHotplugTimer
        interval: 1200
        onTriggered: if (!displayHotplugRestore.running) displayHotplugRestore.running = true
    }

    Variants {
        model: Quickshell.screens

        IslandHost {
            required property var modelData
            screen: modelData
        }
    }
}
