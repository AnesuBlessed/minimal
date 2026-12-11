import Quickshell
import Quickshell.Io
import QtQuick
import "core"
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
        blurSaver.request(shellRoot.blurSaverActive)
        blurMarker.update()
        AlertService.start()
        NightLightService.start()
        SoundService.start()
    }

    // Restarts awww-daemon (and repaints) if it aborts; its panic message is
    // kept in ~/.local/state/minimal/wallpaper-daemon.log. The watcher ends
    // with the shell; one runs per user (a second one waits its turn).
    Process {
        id: wallpaperWatch
        running: true
        command: [Quickshell.shellDir + "/build/minimal-native", "wallpaper", "watch"]
        onExited: code => { if (code !== 0) wallpaperWatchRetry.restart() }
    }
    Timer {
        id: wallpaperWatchRetry
        interval: 60000
        onTriggered: wallpaperWatch.running = true
    }

    // New pictures in the wallpaper folders get their picker thumbnail as
    // soon as they finish copying, not when the picker next opens; the
    // Island's gallery list reloads too. Ends with the shell.
    Process {
        id: libraryWatch
        running: true
        command: [Quickshell.shellDir + "/build/minimal-native", "wallpaper", "library-watch"]
        stdout: SplitParser {
            onRead: line => { if (line === "LIBRARY=changed") WallpaperService.refresh() }
        }
        onExited: code => { if (code !== 0) libraryWatchRetry.restart() }
    }
    Timer {
        id: libraryWatchRetry
        interval: 60000
        onTriggered: libraryWatch.running = true
    }

    // Settings → Appearance → "Turn off blur on battery". Hyprland's blur is
    // the largest GPU cost on integrated graphics; the script only restores
    // blur it turned off itself.
    readonly property bool blurSaverActive: Config.appearance.blurOffOnBattery
        && BatteryService.onBattery
    onBlurSaverActiveChanged: blurSaver.request(blurSaverActive)
    // Glass is only see-through while Hyprland really blurs behind it. The
    // blur can be off for reasons the shell does not choose (hardware.lua on
    // weak GPUs, a user's own config), so ask Hyprland: at start, after each
    // config reload and after the blur saver ran. The saver's own state
    // counts at once, before its script finishes.
    property bool compositorBlur: true
    readonly property bool surfacesBlurred: compositorBlur && !blurSaverActive
    Binding {
        target: SurfaceMaterial
        property: "backdropBlur"
        value: shellRoot.surfacesBlurred
    }
    // Rofi is not part of the shell: native/minimal-ctl.c reads this marker
    // and gives the launcher and clipboard an opaque window meanwhile.
    onSurfacesBlurredChanged: blurMarker.update()
    Process {
        id: blurMarker
        function update(): void {
            command = ["sh", "-c", shellRoot.surfacesBlurred
                ? 'rm -f "$XDG_RUNTIME_DIR/minimal-blur-off"'
                : 'touch "$XDG_RUNTIME_DIR/minimal-blur-off"']
            running = false
            running = true
        }
    }
    Process {
        id: blurProbe
        running: true
        command: ["hyprctl", "-j", "getoption", "decoration:blur:enabled"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const option = JSON.parse(text)
                    const value = option.int !== undefined ? option.int : option.bool
                    shellRoot.compositorBlur = value === true || Number(value) === 1
                } catch (error) {
                    // Unknown answer: keep the last known state.
                }
            }
        }
    }
    Connections {
        target: HyprlandService
        function onTopologyChanged(): void { blurProbe.running = true }
    }
    Process {
        id: blurSaver
        property string pending: ""
        function request(off: bool): void {
            pending = off ? "off" : "on"
            if (!running)
                launch()
        }
        function launch(): void {
            command = [Quickshell.shellDir + "/scripts/blur-saver.sh", pending]
            pending = ""
            running = true
        }
        onExited: code => {
            if (code !== 0)
                console.warn("Minimal: could not change compositor blur for the power source")
            if (pending !== "")
                launch()
            else
                blurProbe.running = true
        }
    }

    // Chores that need not compete with the first frame: on a dual-core
    // machine every process started at login delays the Island. They run
    // a few seconds after the shell is up.
    Timer {
        interval: 4000
        running: true
        onTriggered: {
            appDarkTheme.running = true
            wallpaperLibrary.running = true
            loginVideoLibrary.running = true
        }
    }

    // Also prepares the directory for existing installations after an update.
    Process {
        id: wallpaperLibrary
        command: [Quickshell.shellDir + "/scripts/wallpaper-library.sh"]
        onExited: code => { if (code !== 0) console.warn("Minimal: could not create ~/Pictures/Wallpapers") }
    }

    // Keep a dedicated library available on upgrades as well as fresh installs.
    Process {
        id: loginVideoLibrary
        command: [Quickshell.shellDir + "/scripts/login-videoctl.sh", "library"]
        onExited: code => { if (code !== 0) console.warn("Minimal: could not create ~/Videos/Minimal Login") }
    }

    // Session-wide application preference is independent of Minimal's own mode.
    Process {
        id: appDarkTheme
        command: [Quickshell.shellDir + "/scripts/app-theme.sh", "apply"]
        onExited: code => { if (code !== 0) console.warn("Minimal: application dark preference could not be fully applied") }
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
            else {
                shellRoot.hotplugAttempts = 0
                wallpaperHotplugRepaint.running = true
            }
        }
    }
    // awww only knows the outputs that existed when it started; name every
    // current output again after a hotplug so the new screen is not black.
    Process {
        id: wallpaperHotplugRepaint
        command: [Quickshell.shellDir + "/build/minimal-native", "wallpaper", "repaint"]
        onExited: code => {
            if (code !== 0)
                console.warn("Minimal: could not repaint wallpaper on the new display")
        }
    }
    Connections {
        target: HyprlandService
        function onDisplayHotplugged(): void { shellRoot.queueHotplugRestore() }
    }
    Timer {
        id: displayHotplugTimer
        interval: 1200
        running: shellRoot.hotplugPending
        onTriggered: shellRoot.maybeRunHotplugRestore()
    }

    // Each part below is built from its file by SafePanel (core/), so a
    // mistake in one of them costs only that part: the password dialog and
    // the power menu keep working when the Island does not load, and the
    // other way round.
    Variants {
        model: Quickshell.screens

        SafePanel {
            required property var modelData
            label: "The Island"
            source: Qt.resolvedUrl("island/IslandHost.qml")
            properties: ({ screen: modelData })
            notify: modelData === Quickshell.screens[0]
            showOnScreen: true
        }
    }

    // Wallpaper picker (Super+W): built only while open. minimal-native ctl reaches
    // it through ShellActions' control socket, so no second Quickshell starts.
    SafePanel {
        id: picker
        label: "The wallpaper picker"
        source: Qt.resolvedUrl("picker/PickerHost.qml")
    }
    Connections {
        target: ShellActions
        function onPickerToggleRequested(): void { if (picker.object) picker.object.toggle() }
        function onPickerOpenRequested(): void { if (picker.object) picker.object.open = true }
        function onPickerCloseRequested(): void { if (picker.object) picker.object.open = false }
    }

    // Full-screen power menu (Super+Escape, the Island's power icon).
    Variants {
        model: Quickshell.screens

        SafePanel {
            required property var modelData
            label: "The power menu"
            source: Qt.resolvedUrl("panels/PowerOverlay.qml")
            properties: ({ screen: modelData })
            notify: modelData === Quickshell.screens[0]
        }
    }

    // Password dialog for polkit (native/minimal-polkit.c asks, the
    // dialog shows on the monitor the Island presents on).
    Variants {
        model: Quickshell.screens

        SafePanel {
            required property var modelData
            label: "The password dialog"
            source: Qt.resolvedUrl("panels/PolkitDialog.qml")
            properties: ({ screen: modelData })
            notify: modelData === Quickshell.screens[0]
        }
    }

    // Area selector for the capture keys and the Capture page.
    Variants {
        model: Quickshell.screens

        SafePanel {
            required property var modelData
            label: "The area selector"
            source: Qt.resolvedUrl("panels/RegionSelect.qml")
            properties: ({ screen: modelData })
            notify: modelData === Quickshell.screens[0]
        }
    }
    Connections {
        target: ShellActions
        function onCaptureRequested(action, output): void {
            CaptureService.request(action, output)
        }
    }
}
