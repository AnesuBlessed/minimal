import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import "core"
import "services"

ShellRoot {
    id: shellRoot
    readonly property bool hyprlandSession: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
    property bool hotplugPending: false
    property int hotplugAttempts: 0
    function queueHotplugRestore(): void {
        if (!hyprlandSession)
            return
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
    function syncBlurMarker(): void {
        // native/minimal-ctl.c (blur_is_off) only reads this marker from
        // XDG_RUNTIME_DIR and ignores it otherwise, so without a runtime dir
        // there is nothing to tell Rofi: do not create a world-readable file
        // in /tmp that can never be honoured.
        const runtime = Quickshell.env("XDG_RUNTIME_DIR")
        if (!runtime) return
        const marker = runtime + "/minimal-blur-off"
        blurMarker.command = shellRoot.surfacesBlurred
            ? ["rm", "-f", marker] : ["touch", marker]
        blurMarker.running = false
        blurMarker.running = true
    }
    Component.onCompleted: {
        ShellState.start()
        WallpaperService.bootstrap(false)
        displayAutostart.running = shellRoot.hyprlandSession
        blurSaver.request(shellRoot.blurSaverActive)
        syncBlurMarker()
        AlertService.start()
        NightLightService.start()
        SoundService.start()
        // Create the singleton at startup: its IPC target (`theme-export`) did
        // not exist until Settings happened to ask for a refresh, and stale
        // exports stayed stale after a restart.
        ThemeExportService.refresh()
        // Start the resident-app watcher even if Settings is never opened.
        AppLifecycleService.start()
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
    // soon as they finish copying. Invalidate cached images even when an
    // existing file was replaced without changing its name.
    Process {
        id: libraryWatch
        running: true
        command: [Quickshell.shellDir + "/build/minimal-native", "wallpaper", "library-watch"]
        stdout: SplitParser {
            onRead: line => { if (line === "LIBRARY=changed") WallpaperService.thumbnailRevision++ }
        }
        onExited: code => { if (code !== 0) libraryWatchRetry.restart() }
    }
    Timer {
        id: libraryWatchRetry
        interval: 60000
        onTriggered: libraryWatch.running = true
    }

    SafePanel {
        label: "Clipboard history"
        source: Qt.resolvedUrl("panels/ClipboardPanel.qml")
    }

    SafePanel {
        label: "The app launcher"
        source: Qt.resolvedUrl("panels/AppLauncher.qml")
    }

    // Cache freshness is maintained away from Super+A's hot path. The watcher
    // reconciles once at shell start and then marks only changed .desktop
    // entries; minimal-native ctl checks that stamp instead of walking every
    // XDG application directory before it launches Rofi.
    Process {
        id: rofiCacheWatch
        running: true
        command: [Quickshell.shellDir + "/build/minimal-native", "rofi", "cache-watch"]
        onExited: code => { if (code !== 0) rofiCacheWatchRetry.restart() }
    }
    Timer {
        id: rofiCacheWatchRetry
        interval: 60000
        onTriggered: rofiCacheWatch.running = true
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
    onSurfacesBlurredChanged: syncBlurMarker()
    Process {
        id: blurMarker
    }
    Process {
        id: blurProbe
        running: true
        command: [Quickshell.shellDir + "/build/minimal-native", "blur", "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                const value = text.trim()
                shellRoot.compositorBlur = value === "1"
            }
        }
    }
    Connections {
        target: HyprlandService
        function onTopologyChanged(): void {
            // A reload re-applies hyprland.lua, which turns blur back on and
            // defeats the battery saver. Re-assert it before probing, so the
            // marker and the compositor cannot disagree.
            if (shellRoot.blurSaverActive)
                blurSaver.request(true)
            blurProbe.running = true
        }
        function onDisplayHotplugged(): void { shellRoot.queueHotplugRestore() }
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
            command = [Quickshell.shellDir + "/build/minimal-native", "blur", pending]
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

    // Parse the slowest first opens once per shell, after the login frame.
    // Keep only compiled components. The Island's Loaders still own all
    // instances, visibility, eviction and error recovery on each screen.
    Timer {
        interval: 2100
        running: true
        repeat: false
        property var definitions: []
        onTriggered: {
            definitions = ["SettingsPage", "WeatherPage", "ControlCenter"].map(name =>
                Qt.createComponent(Qt.resolvedUrl("panels/" + name + ".qml"),
                    Component.Asynchronous))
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

    // No permanent cleaner process. Leave login alone, then check every
    // six hours at idle I/O priority. An overlapping scan can wait.
    Process {
        id: cacheCare
        command: ["nice", "-n", "19", "ionice", "-c", "3", "bash",
            Quickshell.shellDir + "/scripts/cache-care.sh", "--auto"]
        onExited: code => {
            if (code !== 0)
                console.warn("Minimal: cache maintenance skipped, check minimal-doctor")
        }
    }
    Timer {
        interval: 90000
        running: true
        onTriggered: {
            cacheCare.running = true
            cacheInterval.start()
        }
    }
    Timer {
        id: cacheInterval
        interval: 6 * 60 * 60 * 1000
        repeat: true
        onTriggered: if (!cacheCare.running) cacheCare.running = true
    }

    // Also prepares the directory for existing installations after an update.
    Process {
        id: wallpaperLibrary
        command: [Quickshell.shellDir + "/build/minimal-native", "wallpaper", "library"]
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
            else shellRoot.hotplugAttempts = 0
        }
    }
    // Wallpaper repaint on topology changes is handled by WallpaperService
    // listening to HyprlandService.topologyChanged — no separate process.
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
        function onCaptureRequested(action, output): void {
            CaptureService.request(action, output)
        }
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
}
