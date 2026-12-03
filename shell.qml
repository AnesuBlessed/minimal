import Quickshell
import Quickshell.Io
import QtQuick
import "core"
import "island"
import "services"

ShellRoot {
    id: shellRoot
    property bool hotplugPending: false
    property int hotplugAttempts: 0
    function queueHotplugRestore(): void {
        hotplugAttempts = 0
        hotplugPending = true
        displayHotplugTimer.restart()
    }
    function retryHotplugRestore(): void {
        if (hotplugAttempts >= 6) return
        hotplugAttempts += 1
        hotplugPending = true
        displayHotplugTimer.restart()
    }
    function maybeRunHotplugRestore(): void {
        if (!hotplugPending || displayAutostart.running || displayHotplugRestore.running) return
        hotplugPending = false
        displayHotplugRestore.running = true
    }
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
        onRunningChanged: if (!running && shellRoot.hotplugPending) displayHotplugTimer.restart()
        onExited: code => { if (code !== 0) shellRoot.retryHotplugRestore() }
    }
    Process {
        id: displayHotplugRestore
        command: [Quickshell.shellDir + "/scripts/display-autostart.sh", "--hotplug"]
        onRunningChanged: if (!running && shellRoot.hotplugPending) displayHotplugTimer.restart()
        onExited: code => {
            if (code !== 0) shellRoot.retryHotplugRestore()
            else shellRoot.hotplugAttempts = 0
        }
    }
    Connections {
        target: HyprlandService
        function onDisplayHotplugged(): void { shellRoot.queueHotplugRestore() }
    }
    Timer {
        id: displayHotplugTimer
        interval: 1200
        onTriggered: shellRoot.maybeRunHotplugRestore()
    }

    Variants {
        model: Quickshell.screens

        IslandHost {
            required property var modelData
            screen: modelData
        }
    }
}
