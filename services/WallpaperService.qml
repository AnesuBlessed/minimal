pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

// Sole owner of the wallpaper + palette transaction.
//
// Every mutation goes through `build/minimal-native`, which applies the
// wallpaper with awww (formerly swww), regenerates the Material palette, rewrites the
// Hyprland / foot / rofi consumers, refreshes the launcher crops and records
// the current selection. The QML side never shells out to ad-hoc helpers, so
// there is exactly one implementation of "apply a wallpaper".
QtObject {
    id: root

    property var wallpapers: []
    property string currentWallpaper: ""
    property string pendingWallpaper: ""
    property string previousWallpaper: ""
    property string pendingScheme: ""
    property string previousScheme: ""
    property string pendingThemeSourceMode: ""
    property string pendingThemeSourceColor: ""
    property bool pendingRememberCustom: false
    property bool loading: false
    property bool applying: false
    property bool backendAvailable: false
    property string backendState: "starting"
    property string backendDetail: "Checking the awww renderer…"
    property string operationState: "idle"
    property string operationKind: ""
    property string operationOutput: ""
    property string operationError: ""
    property string errorMessage: ""
    property bool paletteAvailable: Theme.generatedAvailable

    readonly property string helperPath:
        Quickshell.shellDir + "/build/minimal-native"
    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME")
        || (Quickshell.env("HOME") + "/.local/state")
    readonly property string currentWallpaperFilePath:
        stateHome + "/minimal/current_wallpaper"
    readonly property var searchPaths: Config.wallpaper.directories.map(path =>
        path.startsWith("/") ? path : Quickshell.env("HOME") + "/" + path)
    readonly property string currentName: displayName(currentWallpaper)
    readonly property bool busy: operationProcess.running
    readonly property string statusLabel: errorMessage
        || (backendState !== "ready" ? backendDetail
        : currentWallpaper ? currentName : "No wallpaper selected")

    signal wallpaperApplied(string path, bool paletteUpdated)

    function displayName(path: string): string {
        const name = path.substring(path.lastIndexOf("/") + 1)
            .replace(/\.[^.]+$/, "").replace(/[-_]+/g, " ")
        return name.replace(/\b\w/g, character => character.toUpperCase())
    }

    function imageSource(path: string): string {
        return path ? "file://" + path.split("/").map(encodeURIComponent)
            .join("/") : ""
    }

    function setTarget(target: string): bool {
        return SettingsStore.setWallpaperTarget(target)
    }

    function setTransition(transition: string): bool {
        return SettingsStore.setWallpaperTransition(transition)
    }

    function setTransitionDuration(duration: real): bool {
        return SettingsStore.setWallpaperTransitionDuration(duration)
    }

    function resetPreferences(): void {
        SettingsStore.resetWallpaper()
    }

    function parseStatus(text: string): void {
        for (const line of text.split("\n")) {
            if (line.startsWith("CURRENT="))
                currentWallpaper = line.substring(8).trim()
            if (!line.startsWith("STATE="))
                continue
            backendState = line.substring(6).trim()
            backendAvailable = backendState === "ready"
            if (backendState === "ready")
                backendDetail = "awww renderer ready"
            else if (backendState === "starting")
                backendDetail = "Starting the awww renderer…"
            else if (backendState === "missing")
                backendDetail = "awww is missing; run minimal-update to install it"
            else
                backendDetail = "awww is unavailable; Retry to check again"
        }
    }

    // `wallpaper set` may be started by the in-shell picker or by its
    // standalone fallback. Watch the committed state so both paths update
    // overlays and the shell's active-wallpaper label without a restart.
    function syncCommittedWallpaper(raw: string): void {
        const committed = String(raw || "").trim()
        if (applying) {
            // The in-shell apply publishes its optimistic preview immediately;
            // its own atomic state-file rename is acknowledged on completion.
            if (committed && committed === pendingWallpaper)
                currentWallpaper = committed
            return
        }
        currentWallpaper = committed
    }

    function beginOperation(kind: string, command: var): bool {
        if (operationProcess.running)
            return false
        // The helper reads settings.json (scheme, mode, colour source), so
        // a change still waiting in the store's write debounce must land first.
        SettingsStore.flush()
        operationKind = kind
        operationOutput = ""
        operationError = ""
        operationProcess.command = command
        operationProcess.running = true
        return true
    }

    function refresh(): void {
        if (discoveryProcess.running)
            return
        loading = true
        discoveryProcess.command = [helperPath, "wallpaper", "list"]
        discoveryProcess.running = true
    }

    // Re-apply the current wallpaper after the output topology changes.
    // awww loses its surfaces when a monitor is added, removed or reloaded.
    function repaint(): void {
        if (busy || applying)
            return
        beginOperation("repaint", [helperPath, "wallpaper", "repaint"])
    }

    // Applies picks made by the in-shell picker in this process. The service
    // owns the Process, so it can preview the selected image immediately,
    // commit it when native publishes the lock-screen derivative, and restore
    // the previous selection if the transaction fails.
    function applyWallpaper(rawPath: string, transition: string,
            duration: real, targetAll: bool, reducedMotion: bool): bool {
        if (!rawPath || busy || applying)
            return false
        let path = String(rawPath)
        if (path.indexOf("file://") === 0)
            path = decodeURIComponent(path.substring(7))
        if (!path)
            return false

        previousWallpaper = currentWallpaper || currentWallpaperFile.text().trim()
        pendingWallpaper = path
        currentWallpaper = path
        applying = true
        operationState = "applying"
        errorMessage = ""

        const seconds = Number(duration)
        const safeDuration = Number.isFinite(seconds)
            ? Math.max(0.3, Math.min(2.5, seconds)) : 0.9
        const args = [helperPath, "wallpaper", "set", path,
            "--transition", transition,
            "--duration", safeDuration.toFixed(1), "--preview-palette"]
        if (targetAll)
            args.push("--monitor", "all")
        if (reducedMotion)
            args.push("--reduced-motion")
        if (beginOperation("apply", args))
            return true

        currentWallpaper = previousWallpaper
        previousWallpaper = ""
        pendingWallpaper = ""
        applying = false
        operationState = "idle"
        return false
    }

    function bootstrap(manual: bool): void {
        if (busy || applying)
            return
        backendState = manual ? "starting" : "starting"
        backendDetail = manual ? "Re-checking the awww renderer…"
            : "Starting the awww renderer…"
        errorMessage = ""
        beginOperation("probe", [helperPath, "wallpaper", "probe"])
    }

    function retry(): void {
        bootstrap(true)
    }

    function changeScheme(scheme: string): void {
        if (scheme === Config.wallpaper.scheme || busy || applying
                || (Config.appearance.themeSourceMode === "wallpaper"
                    && !currentWallpaper))
            return
        pendingScheme = scheme
        previousScheme = Config.wallpaper.scheme
        if (!SettingsStore.setScheme(scheme)) {
            pendingScheme = ""
            previousScheme = ""
            return
        }
        errorMessage = ""
        operationState = "changingScheme"
        if (Config.appearance.themeSourceMode === "color") {
            beginOperation("colorScheme", [helperPath, "theme", "color",
                Config.appearance.themeSourceColor])
        } else {
            beginOperation("scheme", [helperPath, "theme", "refresh"])
        }
    }

    function refreshPaletteForMode(): bool {
        if (busy || applying)
            return false
        errorMessage = ""
        operationState = "changingMode"
        if (Config.appearance.themeSourceMode === "color") {
            return beginOperation("mode", [helperPath, "theme", "color",
                Config.appearance.themeSourceColor])
        }
        return beginOperation("mode", [helperPath, "theme", "refresh"])
    }

    function changeThemeSource(mode: string, color: string,
            rememberCustom: bool): bool {
        const normalized = SettingsStore.normalizedThemeColor(color)
        if (busy || applying
                || (mode === "wallpaper" && !currentWallpaper)
                || (mode !== "wallpaper" && mode !== "color")
                || (mode === "color" && !normalized))
            return false
        if (mode === Config.appearance.themeSourceMode
                && (mode === "wallpaper"
                    || normalized === Config.appearance.themeSourceColor)) {
            if (mode === "color" && rememberCustom)
                SettingsStore.setThemeSourceColor(normalized, true)
            return false
        }
        errorMessage = ""
        operationState = "changingThemeSource"
        pendingThemeSourceMode = mode
        pendingThemeSourceColor = normalized
        pendingRememberCustom = rememberCustom
        if (mode === "color") {
            return beginOperation("themeSource", [helperPath, "theme", "color",
                normalized])
        }
        return beginOperation("themeSource", [helperPath, "theme", "refresh"])
    }

    function finishOperation(exitCode: int): void {
        const kind = operationKind
        const output = operationOutput
        const detail = operationError.trim()
        // Native stderr names the failing step (publication, Hyprland reload).
        // Keep it in the journal for later sessions; the UI text is transient.
        if (detail.length > 0)
            console.warn("Minimal wallpaper:", detail)
        parseStatus(output)
        operationKind = ""

        if (kind === "probe") {
            operationState = "idle"
            if (backendState !== "ready")
                errorMessage = exitCode === 0 ? "" : (detail || backendDetail)
            return
        }

        if (kind === "repaint") {
            operationState = "idle"
            if (exitCode !== 0)
                errorMessage = detail || "Wallpaper could not be repainted"
            return
        }

        if (kind === "apply") {
            applying = false
            const committed = exitCode === 0 && output.includes("COMMITTED=true")
            // A file watch can arrive just after the process exits. Keep the
            // committed colours visible across that handoff.
            if (committed && Theme.wallpaperPreview)
                Theme.loadPalette(JSON.stringify(Theme.wallpaperPreview))
            Theme.wallpaperPreview = null
            if (committed) {
                const applied = pendingWallpaper
                currentWallpaper = applied
                pendingWallpaper = ""
                previousWallpaper = ""
                paletteAvailable = true
                errorMessage = ""
                operationState = "idle"
                wallpaperApplied(applied, output.includes("PALETTE=updated"))
            } else {
                currentWallpaper = previousWallpaper
                    || currentWallpaperFile.text().trim()
                pendingWallpaper = ""
                previousWallpaper = ""
                errorMessage = detail || "Wallpaper could not be applied"
                operationState = "idle"
                recoveryTimer.restart()
            }
            return
        }

        if (kind === "scheme" || kind === "colorScheme") {
            const committed = exitCode === 0 && output.includes("PALETTE=updated")
            if (committed) {
                paletteAvailable = true
                errorMessage = ""
                wallpaperApplied(currentWallpaper, true)
            } else {
                if (previousScheme.length > 0)
                    SettingsStore.setScheme(previousScheme)
                errorMessage = detail || "Palette generation failed"
            }
            pendingScheme = ""
            previousScheme = ""
            operationState = "idle"
            return
        }

        if (kind === "mode") {
            const committed = exitCode === 0 && output.includes("PALETTE=updated")
            if (committed) {
                paletteAvailable = true
                errorMessage = ""
                wallpaperApplied(currentWallpaper, true)
            } else {
                errorMessage = detail || "Theme mode could not be regenerated"
            }
            operationState = "idle"
            return
        }

        if (kind === "themeSource") {
            const committed = exitCode === 0 && output.includes("PALETTE=updated")
            if (committed) {
                if (pendingThemeSourceMode === "color")
                    SettingsStore.setThemeSourceColor(
                        pendingThemeSourceColor, pendingRememberCustom)
                else
                    SettingsStore.setThemeSourceWallpaper()
                pendingThemeSourceMode = ""
                pendingThemeSourceColor = ""
                pendingRememberCustom = false
                paletteAvailable = true
                errorMessage = ""
                wallpaperApplied(currentWallpaper, true)
            } else {
                errorMessage = detail || "Theme source generation failed"
            }
            operationState = "idle"
        }
    }

    function operationLine(line: string): void {
        if (!line.startsWith("PREVIEW=")) {
            operationOutput += line + "\n"
            return
        }
        if (operationKind !== "apply" || !applying)
            return
        try {
            const palette = JSON.parse(line.substring(8))
            if (palette.dark && palette.light && palette.dark.primary && palette.light.primary)
                Theme.wallpaperPreview = palette
        } catch (error) {
            console.warn("Minimal: invalid wallpaper preview", error)
        }
    }

    property Process discoveryProcess: Process {
        stdout: StdioCollector {
            onStreamFinished: {
                const rows = []
                const seen = new Set()
                const thumbDir = Quickshell.env("XDG_CACHE_HOME")
                    || (Quickshell.env("HOME") + "/.cache")
                for (const line of text.split("\n")) {
                    if (!line.trim())
                        continue
                    // `path<TAB>thumb-name` — the shared 500px JPEG thumbnail
                    // generated by `minimal-native wallpaper thumbs`.
                    const sep = line.indexOf("\t")
                    const path = (sep >= 0 ? line.substring(0, sep)
                        : line).trim()
                    if (!path || seen.has(path))
                        continue
                    seen.add(path)
                    const thumbName = sep >= 0
                        ? line.substring(sep + 1).trim() : ""
                    const thumb = thumbName
                        ? root.imageSource(thumbDir + "/minimal/thumbs/"
                            + thumbName) : ""
                    rows.push({
                        path: path,
                        name: root.displayName(path),
                        source: root.imageSource(path),
                        thumb: thumb
                    })
                }
                root.wallpapers = rows
            }
        }
        onExited: exitCode => {
            root.loading = false
            if (exitCode !== 0)
                root.errorMessage = "Wallpaper scan failed"
        }
    }

    property Process operationProcess: Process {
        stdout: SplitParser {
            onRead: line => root.operationLine(line)
        }
        stderr: StdioCollector {
            onStreamFinished: root.operationError = text
        }
        onExited: exitCode => root.finishOperation(exitCode)
    }

    property FileView currentWallpaperFile: FileView {
        path: root.currentWallpaperFilePath
        watchChanges: true
        blockLoading: true
        preload: true
        printErrors: false
        onLoaded: root.syncCommittedWallpaper(text())
        onFileChanged: reload()
    }

    property Timer healthTimer: Timer {
        // Recovery-only polling: while the renderer is ready we trust it —
        // a dead awww daemon surfaces as an error on the next operation and
        // flips state, which re-arms this timer. No steady-state process
        // spawns every 20 seconds.
        interval: 20000
        repeat: true
        running: root.backendState !== "ready" && !root.busy && !root.applying
        onTriggered: root.bootstrap(false)
    }

    property Timer recoveryTimer: Timer {
        interval: 600
        onTriggered: root.bootstrap(true)
    }

    // Wallpaper repaint on display topology changes: HyprlandService fires
    // topologyChanged on monitor add/remove/reload. The wallpaper service
    // repaints itself here, so shell.qml does not need a separate
    // wallpaperHotplugRepaint process.
    property Connections topologyConnections: Connections {
        target: HyprlandService
        function onTopologyChanged(): void {
            if (!root.busy && !root.applying)
                root.repaint()
        }
    }
}