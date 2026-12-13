pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Qt.labs.folderlistmodel
import "../../services" as Services

// Minimal picker theme + backend bridge.
//
// Reads the same palette file as the shell (written atomically by
// `minimal-native`), so the picker always matches the running theme. All
// wallpaper mutations go through `minimal-native`, which owns swww, the
// palette, the launcher crops and the state file.
QtObject {
    id: root

    readonly property string home: Quickshell.env("HOME")
    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME")
        || (home + "/.local/state")
    readonly property string cacheHome: Quickshell.env("XDG_CACHE_HOME")
        || (home + "/.cache")
    // Standalone, Quickshell's root is the picker directory; inside the
    // desktop shell (PickerHost) it is the checkout itself.
    readonly property string repoRoot: {
        const env = Quickshell.env("MINIMAL_ROOT")
        if (env)
            return env
        const dir = String(Quickshell.shellDir).replace(/\/+$/, "")
        return dir.endsWith("/picker") ? dir.slice(0, -7) : dir
    }
    readonly property bool shellHosted: {
        const dir = String(Quickshell.shellDir).replace(/\/+$/, "")
        return !dir.endsWith("/picker")
    }
    readonly property string configPath: repoRoot + "/picker/config.json"

    // Layouts call close() (Esc, or after applying) instead of Qt.quit():
    // inside the desktop shell, quitting would take the whole shell down.
    // PickerHost closes the windows; the standalone fallback then quits.
    // Deferred, so the layout calling it is not destroyed mid-handler.
    signal closeRequested()
    function close(): void {
        Qt.callLater(root.closeRequested)
    }
    readonly property string nativeBinary: repoRoot + "/build/minimal-native"
    readonly property string palettePath: stateHome + "/minimal/palette.json"
    readonly property string settingsPath: (Quickshell.env("XDG_CONFIG_HOME")
        || (home + "/.config")) + "/minimal/settings.json"
    // Wallpaper options mirrored from the shell settings so picker applies
    // behave exactly like applies from the in-shell wallpaper page.
    readonly property var validTransitions: [
        "fade", "slide", "wipe", "wave", "expand", "contract",
        "spotlight", "random"
    ]
    property string settingsTransition: "random"
    property real settingsDuration: 0.9
    property bool settingsReducedMotion: false
    property bool settingsTargetAll: false
    property string settingsCornerStyle: "balanced"
    readonly property real cornerScale: settingsCornerStyle === "subtle" ? 0.72
        : settingsCornerStyle === "round" ? 1.22 : 1
    readonly property int radiusSmall: Math.round(6 * cornerScale)
    readonly property int radiusMedium: Math.round(8 * cornerScale)
    readonly property int radiusLarge: Math.round(10 * cornerScale)
    // Flat picker symlink recorded by `wallpaper set`, so active-card
    // comparisons match the paths FolderListModel exposes. The raw canonical
    // path remains in state/current_wallpaper for every other consumer.
    readonly property string currentWallpaperPath: wallpaperDir + "/.current"
    readonly property string wallpaperDir: cacheHome + "/minimal/picker"
    readonly property string wallpaperFolder: "file://" + wallpaperDir
    readonly property string wallpaperBase: "file://" + wallpaperDir + "/"
    // Pictures and videos are shown apart. The layouts filter their folder
    // model with shownFilters; these two models only count each kind.
    readonly property var imageExtensions: ["png", "jpg", "jpeg", "webp"]
    readonly property var videoExtensions: ["mp4", "webm", "mov", "avi", "mkv", "gif",
        "m4v", "flv", "wmv", "mpeg", "3gp"]
    property string mediaKind: "pictures"
    // FolderListModel filters are case-sensitive; native also lists IMG.JPG.
    function globs(extensions: var): var {
        const patterns = []
        for (const ext of extensions)
            patterns.push("*." + ext, "*." + ext.toUpperCase())
        return patterns
    }
    property FolderListModel pictureCounter: FolderListModel {
        folder: root.wallpaperFolder
        showDirs: false
        nameFilters: root.globs(root.imageExtensions)
    }
    property FolderListModel videoCounter: FolderListModel {
        folder: root.wallpaperFolder
        showDirs: false
        nameFilters: root.globs(root.videoExtensions)
    }
    readonly property int pictureCount: pictureCounter.count
    readonly property int videoCount: videoCounter.count
    // The chosen kind, unless it is empty and the other is not.
    readonly property string shownKind: mediaKind === "videos"
        ? (videoCount > 0 || pictureCount === 0 ? "videos" : "pictures")
        : (pictureCount > 0 || videoCount === 0 ? "pictures" : "videos")
    readonly property var shownFilters: globs(shownKind === "videos" ? videoExtensions : imageExtensions)
    function toggleKind(): void {
        mediaKind = shownKind === "videos" ? "pictures" : "videos"
    }
    readonly property string thumbDir: cacheHome + "/minimal/thumbs"
    readonly property string thumbBase: "file://" + thumbDir + "/"

    // Typefaces shared with the shell (core/Typefaces.qml): Bebas Neue for
    // figures, Montserrat for tracked capitals, Jost for soft text. Loaded
    // from the checkout, with the fontconfig names install.sh registers as
    // the fallback.
    readonly property string fontAssets: repoRoot + "/assets/fonts/display/"
    readonly property FontLoader numeralLoader: FontLoader {
        source: "file://" + root.fontAssets + "BebasNeue-Regular.ttf"
    }
    readonly property FontLoader headingLoader: FontLoader {
        source: "file://" + root.fontAssets + "Montserrat-SemiBold.ttf"
    }
    readonly property FontLoader softLoader: FontLoader {
        source: "file://" + root.fontAssets + "Jost-Regular.ttf"
    }
    readonly property string fontNumeral: numeralLoader.status === FontLoader.Ready
        ? numeralLoader.font.family : "Bebas Neue"
    readonly property string fontHeading: headingLoader.status === FontLoader.Ready
        ? headingLoader.font.family : "Montserrat"
    readonly property string fontSoft: softLoader.status === FontLoader.Ready
        ? softLoader.font.family : "Jost"
    property bool settings24Hour: true
    readonly property string timeFormat: settings24Hour ? "HH:mm" : "h:mm AP"

    property var palette: ({})
    property bool dark: true
    property bool thumbsRunning: false

    readonly property var tokens: dark ? (palette.dark || ({})) : (palette.light || ({}))
    readonly property color fallback: "#a899e6"
    readonly property color accent: tokens.primary || fallback
    readonly property color accentText: tokens.onPrimary || "#1b1226"
    readonly property color accentContainer: tokens.primaryContainer || "#46417f"
    readonly property color bg: tokens.surface || "#121217"
    readonly property color surface: tokens.surfaceContainer || "#202027"
    readonly property color surfaceHigh: tokens.surfaceContainerHigh || "#2a2931"
    readonly property color text: tokens.onSurface || "#e6e1e9"
    readonly property color muted: tokens.onSurfaceVariant || "#c9c5cf"
    readonly property color outline: tokens.outlineVariant || "#48464f"
    readonly property color scrim: dark ? "#05070a" : "#e9e5ee"

    property FileView paletteFile: FileView {
        path: root.palettePath
        watchChanges: true
        blockLoading: true
        preload: true
        printErrors: false
        onLoaded: root.load(text())
        onFileChanged: reload()
    }

    function load(raw: string): void {
        try {
            const parsed = JSON.parse(raw)
            root.palette = parsed
            root.dark = parsed.mode !== "light"
        } catch (error) {
            console.warn("Minimal picker: palette unreadable:", error)
        }
    }

    function apply(raw: string): bool {
        if (!raw)
            return false
        // QML models may hand us a file:// URL; native only accepts local paths.
        let path = String(raw)
        if (path.indexOf("file://") === 0)
            path = decodeURIComponent(path.substring(7))

        if (root.shellHosted) {
            // Keep ownership in the shell so the power overlay can preview the
            // selected source immediately and roll back if native rejects it.
            return Services.WallpaperService.applyWallpaper(path,
                root.settingsTransition, root.settingsDuration,
                root.settingsTargetAll, root.settingsReducedMotion)
        }

        // The standalone picker exits as soon as the user chooses an image;
        // detach the transaction so it can finish generating the lock crop.
        const args = [nativeBinary, "wallpaper", "set", path,
            "--transition", settingsTransition,
            "--duration", settingsDuration.toFixed(1)]
        if (settingsTargetAll)
            args.push("--monitor", "all")
        if (settingsReducedMotion)
            args.push("--reduced-motion")
        Quickshell.execDetached(args)
        return true
    }

    function loadSettings(raw: string): void {
        try {
            const parsed = JSON.parse(raw || "{}")
            const wallpaper = parsed?.wallpaper || {}
            const cornerStyle = parsed?.appearance?.cornerStyle
            settingsCornerStyle = ["subtle", "balanced", "round"].includes(cornerStyle)
                ? cornerStyle : "balanced"
            settingsTransition = validTransitions.includes(wallpaper.transition)
                ? wallpaper.transition : "random"
            const duration = Number(wallpaper.transitionDuration)
            settingsDuration = Number.isFinite(duration)
                ? Math.max(0.3, Math.min(2.5, duration)) : 0.9
            settingsReducedMotion =
                (parsed?.appearance?.reducedMotion === true)
                || (wallpaper.reducedMotion === true)
            settingsTargetAll = wallpaper.target === "all"
            settings24Hour = parsed?.appearance?.use24HourClock !== false
        } catch (error) {
            console.warn("Minimal picker: settings unreadable:", error)
        }
    }

    property FileView settingsFile: FileView {
        path: root.settingsPath
        watchChanges: true
        blockLoading: true
        preload: true
        printErrors: false
        onLoaded: root.loadSettings(text())
        onFileChanged: reload()
    }

    // Not during the picker's first frame: on a 2-core laptop the library
    // scan competed with opening the window. Thumbnails are normally cached
    // already; a new wallpaper still appears, because FolderListModel watches
    // the index this refreshes.
    function generateThumbs(): void {
        if (thumbsRunning || thumbsDelay.running)
            return
        thumbsDelay.start()
    }

    property Timer thumbsDelay: Timer {
        interval: 700
        onTriggered: {
            root.thumbsRunning = true
            root.thumbsProcess.command = [root.nativeBinary, "wallpaper", "thumbs"]
            root.thumbsProcess.running = true
        }
    }

    property Process thumbsProcess: Process {
        onExited: root.thumbsRunning = false
    }
}