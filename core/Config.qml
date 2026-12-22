pragma Singleton
import QtQuick
import Quickshell

QtObject {
    id: root

    readonly property QtObject appearance: QtObject {
        readonly property string mode: {
            const candidate = SettingsStore.value("appearance", "mode", "dark")
            return SettingsStore.validModes.indexOf(candidate) >= 0
                ? candidate : "dark"
        }
        readonly property string material: {
            const candidate = SettingsStore.value("appearance", "material",
                "solid")
            return SettingsStore.validMaterials.indexOf(candidate) >= 0
                ? candidate : "solid"
        }
        readonly property string fontFamily: "Inter"
        readonly property string monoFontFamily: "JetBrainsMono Nerd Font"
        readonly property string stateRoot: {
            const configured = Quickshell.env("XDG_STATE_HOME") || ""
            return configured.length > 0 ? configured
                : Quickshell.env("HOME") + "/.local/state"
        }
        // Runtime palettes are mutable user state; this packaged file is fallback only.
        readonly property string activePalettePath: stateRoot + "/minimal/palette.json"
        readonly property string fallbackPalettePath: Qt.resolvedUrl("../generated/palette.json")
        readonly property real surfaceOpacity: SettingsStore.numberValue(
            "appearance", "surfaceOpacity", 0.96, 0.72, 1)
        readonly property string themeSourceMode: {
            const candidate = SettingsStore.value("appearance",
                "themeSourceMode", "wallpaper")
            return candidate === "color" ? "color" : "wallpaper"
        }
        readonly property string themeSourceColor: {
            const candidate = SettingsStore.value("appearance",
                "themeSourceColor", "")
            return typeof candidate === "string"
                    && /^#[0-9a-fA-F]{6}$/.test(candidate)
                ? candidate.toLowerCase() : ""
        }
        readonly property var customThemeColors: {
            const stored = SettingsStore.value("appearance",
                "customThemeColors", [])
            if (!Array.isArray(stored))
                return []
            const result = []
            for (const candidate of stored) {
                const normalized = SettingsStore.normalizedThemeColor(candidate)
                if (normalized
                        && SettingsStore.themePresetColors.indexOf(normalized) < 0
                        && result.indexOf(normalized) < 0)
                    result.push(normalized)
            }
            return result.slice(-5)
        }
        readonly property bool reducedMotion: SettingsStore.boolValue(
            "appearance", "reducedMotion", false)
        // Compositor blur off while on battery (scripts/blur-saver.sh). Off
        // by default: without blur, glass must turn nearly opaque.
        readonly property bool blurOffOnBattery: SettingsStore.boolValue(
            "appearance", "blurOffOnBattery", false)
        readonly property string motionSpeed: {
            const candidate = SettingsStore.value("appearance", "motionSpeed",
                "balanced")
            return SettingsStore.validMotionSpeeds.indexOf(candidate) >= 0
                ? candidate : "balanced"
        }
        readonly property real motionScale: motionSpeed === "quick" ? 0.76
            : motionSpeed === "calm" ? 1.28 : 1
        readonly property string density: {
            const candidate = SettingsStore.value("appearance", "density",
                "balanced")
            return SettingsStore.validDensities.indexOf(candidate) >= 0
                ? candidate : "balanced"
        }
        readonly property real densityScale: density === "compact" ? 0.86
            : density === "airy" ? 1.12 : 1
        readonly property string cornerStyle: {
            const candidate = SettingsStore.value("appearance", "cornerStyle",
                "balanced")
            return SettingsStore.validCornerStyles.indexOf(candidate) >= 0
                ? candidate : "balanced"
        }
        readonly property real cornerScale: cornerStyle === "subtle" ? 0.72
            : cornerStyle === "round" ? 1.22 : 1
        readonly property string islandStyle: {
            const candidate = SettingsStore.value("appearance", "islandStyle",
                "floating")
            return SettingsStore.validIslandStyles.indexOf(candidate) >= 0
                ? candidate : "floating"
        }
        readonly property bool islandAttached: islandStyle === "attached"
        readonly property bool wallpaperPaletteEnabled: SettingsStore.boolValue(
            "appearance", "wallpaperPaletteEnabled", true)
        readonly property bool use24HourClock: SettingsStore.boolValue(
            "appearance", "use24HourClock", true)
    }

    readonly property QtObject island: QtObject {
        readonly property int topMargin: SettingsStore.numberValue(
            "island", "topMargin", 5, 0, 16)
        // Hyprland adds gaps_out (8 px) and the 1 px border below the
        // exclusive zone, so 23 + 9 - dormantHeight (28) leaves four pixels
        // between the resting pill and tiled windows. The top margin shifts
        // the pill and reserved zone together.
        readonly property int reservedSpace: SettingsStore.numberValue(
            "island", "reservedSpace", 23, 20, 52)
        readonly property int dormantWidth: SettingsStore.numberValue(
            "island", "dormantWidth", 214, 150, 320)
        readonly property int restHeightIncrease: SettingsStore.numberValue(
            "island", "restHeightIncrease", SettingsStore.numberValue(
                "island", "heightIncrease", 0, 0, 32), 0, 32)
        readonly property int hoverHeightIncrease: SettingsStore.numberValue(
            "island", "hoverHeightIncrease", SettingsStore.numberValue(
                "island", "heightIncrease", 0, 0, 32), 0, 32)
        readonly property int dormantHeight: 28
        readonly property bool restScaleSynced: SettingsStore.boolValue(
            "island", "restScaleSynced", true)
        readonly property real restTextScale: SettingsStore.numberValue(
            "island", "restTextScale", 100, 80, 130) / 100
        readonly property real restIconScale: SettingsStore.numberValue(
            "island", "restIconScale", 100, 80, 130) / 100
        readonly property int restItemSpacing: SettingsStore.numberValue(
            "island", "restItemSpacing", 8, 2, 18)
        readonly property var restItemOrder: SettingsStore.stringListValue(
            "island", "restItemOrder", SettingsStore.validRestIslandItems,
            SettingsStore.validRestIslandItems)
        readonly property int restMinimumWidth: 150
        readonly property bool hoverScaleSynced: SettingsStore.boolValue(
            "island", "hoverScaleSynced", true)
        readonly property real hoverTextScale: SettingsStore.numberValue(
            "island", "hoverTextScale", 100, 80, 130) / 100
        readonly property real hoverIconScale: SettingsStore.numberValue(
            "island", "hoverIconScale", 100, 80, 130) / 100
        readonly property real hoverContentScale: Math.max(
            hoverTextScale, hoverIconScale)
        readonly property int hoverItemSpacing: SettingsStore.numberValue(
            "island", "hoverItemSpacing", 8, 2, 20)
        readonly property int hoverEdgePadding: SettingsStore.numberValue(
            "island", "hoverEdgePadding", Math.max(18,
                Math.round(24 * root.appearance.densityScale)), 8, 48)
        readonly property var hoverItemOrder: SettingsStore.stringListValue(
            "island", "hoverItemOrder", SettingsStore.validHoverIslandItems,
            SettingsStore.validHoverIslandItems)
        readonly property bool hoverShowMedia: hoverItemOrder.indexOf("Media") >= 0
        readonly property int hoverWidth: SettingsStore.numberValue(
            "island", "hoverWidth", 470, 470, 760)
        readonly property int hoverHeight: 54
        readonly property int expandedWidth: SettingsStore.numberValue(
            "island", "expandedWidth", 789, 620, 900)
        readonly property int expandedHeight: 300
        readonly property real expandedScale: SettingsStore.numberValue(
            "island", "expandedScale", 100, 80, 120) / 100
        readonly property real expandedTextScale: SettingsStore.numberValue(
            "island", "expandedTextScale", 100, 80, 130) / 100
        readonly property real expandedIconScale: SettingsStore.numberValue(
            "island", "expandedIconScale", 100, 80, 130) / 100
        function expandedPixelSize(baseSize: real, icon: bool): int {
            return Math.max(1, Math.round(baseSize
                * (icon ? 1 : expandedTextScale)
                / expandedScale))
        }
        function expandedTopIconPixelSize(baseSize: real): int {
            return Math.max(1, Math.round(baseSize * expandedIconScale
                / expandedScale))
        }
        readonly property int osdWidth: 320
        readonly property int osdHeight: 46
        readonly property int mediaWidth: 460
        readonly property int mediaHeight: 76
        readonly property int collapseDelay: 420
        readonly property bool autoHide: SettingsStore.boolValue(
            "island", "autoHide", false)
        readonly property int autoHideDelay: SettingsStore.numberValue(
            "island", "autoHideDelay", 1800, 500, 10000)
        readonly property bool showRevealLip: SettingsStore.boolValue(
            "island", "showRevealLip", true)
        readonly property bool borderEnabled: SettingsStore.boolValue(
            "island", "borderEnabled", true)
        readonly property bool expandedItemBordersEnabled: SettingsStore.boolValue(
            "island", "expandedItemBordersEnabled", true)
        readonly property int borderThickness: SettingsStore.numberValue(
            "island", "borderThickness", 1, 1, 4)
        readonly property int revealHeight: 4
        readonly property int osdTimeout: 1800
        readonly property bool hideInFullscreen: true
    }

    readonly property QtObject idle: QtObject {
        readonly property bool managed: SettingsStore.boolValue(
            "idle", "managed", true)
        readonly property int dimMinutes: SettingsStore.numberValue(
            "idle", "dimMinutes", 5, 1, 999)
        readonly property int lockMinutes: SettingsStore.numberValue(
            "idle", "lockMinutes", 10, 1, 999)
        readonly property int displayOffMinutes: SettingsStore.numberValue(
            "idle", "displayOffMinutes", 12, 1, 999)
        readonly property int suspendMinutes: SettingsStore.numberValue(
            "idle", "suspendMinutes", 30, 1, 999)
        readonly property int hibernateMinutes: SettingsStore.numberValue(
            "idle", "hibernateMinutes", 90, 1, 999)
        readonly property int dimPercent: SettingsStore.numberValue(
            "idle", "dimPercent", 10, 5, 90)
        // Power saver also dims the screen to saverBrightness (when it is
        // brighter) and pauses window animations; another mode undoes both.
        readonly property bool saverEffects: SettingsStore.boolValue(
            "idle", "saverEffects", true)
        readonly property int saverBrightness: 40
    }

    readonly property QtObject audio: QtObject {
        readonly property int maxVolumePercent: 100
        // Move playback to headphones, earbuds and USB headsets when they
        // connect or are plugged in. Speakers, HDMI and virtual outputs never
        // take over by themselves.
        readonly property bool autoSwitchOutput: true
        // Pause playback when the headphones, earbuds or USB headset in use
        // are unplugged or disconnect, instead of carrying on through the
        // speakers.
        readonly property bool pauseOnDisconnect: true
    }

    // Event sounds (services/SoundService.qml, scripts/sound.sh): soft
    // generated tones, all on by default at a quiet level. They follow the
    // output's mute and volume like any other sound.
    readonly property QtObject sounds: QtObject {
        readonly property bool enabled: SettingsStore.boolValue(
            "sounds", "enabled", true)
        // Their own level on top of the output volume, 10-100 %.
        readonly property real volume: SettingsStore.numberValue(
            "sounds", "volume", 0.6, 0.1, 1)
        readonly property bool notifications: SettingsStore.boolValue(
            "sounds", "notifications", true)
        readonly property bool critical: SettingsStore.boolValue(
            "sounds", "critical", true)
        readonly property bool capture: SettingsStore.boolValue(
            "sounds", "capture", true)
        readonly property bool charger: SettingsStore.boolValue(
            "sounds", "charger", true)
        readonly property bool battery: SettingsStore.boolValue(
            "sounds", "battery", true)
        readonly property bool volumeKeys: SettingsStore.boolValue(
            "sounds", "volumeKeys", true)
        readonly property bool lock: SettingsStore.boolValue(
            "sounds", "lock", true)
        readonly property bool login: SettingsStore.boolValue(
            "sounds", "login", true)
        readonly property bool devices: SettingsStore.boolValue(
            "sounds", "devices", true)
        readonly property bool errors: SettingsStore.boolValue(
            "sounds", "errors", true)
    }

    readonly property QtObject controlCenter: QtObject {
        readonly property int detailExpandedHeight: 560
        readonly property int detailHeight: 244
        readonly property int detailAnimation: 340
        readonly property int levelConfirmationTimeout: 600
    }

    readonly property QtObject system: QtObject {
        readonly property int metricsInterval: 2000
        readonly property int temperatureInterval: 5000
        readonly property int storageInterval: 30000
        // Keep sampling CPU and network while the island is closed so the
        // System page graphs open full instead of empty.
        readonly property bool backgroundHistory: true
        readonly property string storagePath: "/"
    }

    // Apps left resident after their last window closes (Steam's tray client,
    // LM Studio's background server). A closed app should not hold RAM and
    // swap on this machine.
    readonly property QtObject apps: QtObject {
        readonly property bool closeUnused: SettingsStore.boolValue(
            "apps", "closeUnused", true)
        readonly property int graceMinutes: SettingsStore.numberValue(
            "apps", "graceMinutes", 10, 2, 120)
        // A minute is often enough for a ten-minute grace period and keeps
        // /proc + desktop-entry scans off the slow disk every few seconds.
        readonly property int scanInterval: 60000
    }

    readonly property QtObject animations: QtObject {
        readonly property int fast: root.appearance.reducedMotion ? 1
            : Math.round(150 * root.appearance.motionScale)
        readonly property int normal: root.appearance.reducedMotion ? 1
            : Math.round(220 * root.appearance.motionScale)
        readonly property int large: root.appearance.reducedMotion ? 1
            : Math.round(300 * root.appearance.motionScale)
        readonly property int surfaceMorph: root.appearance.reducedMotion ? 1
            : Math.round(270 * root.appearance.motionScale)
        readonly property int profileFeedbackRise: root.appearance.reducedMotion ? 1
            : Math.round(220 * root.appearance.motionScale)
        readonly property int profileFeedbackHold: root.appearance.reducedMotion ? 1
            : Math.round(300 * root.appearance.motionScale)
        readonly property int profileFeedbackFade: root.appearance.reducedMotion ? 1
            : Math.round(480 * root.appearance.motionScale)
    }

    readonly property QtObject insights: QtObject {
        readonly property int width: root.island.expandedWidth
        readonly property int height: 440
        readonly property int pageTransition: root.appearance.reducedMotion ? 1
            : Math.round(220 * root.appearance.motionScale)
        readonly property int hourlyPreviewCount: 12
        readonly property int dailyPreviewCount: 7
    }

    readonly property QtObject dashboard: QtObject {
        readonly property int width: root.island.expandedWidth
        readonly property int height: 440
        readonly property bool showHero: SettingsStore.boolValue(
            "dashboard", "showHero", true)
        readonly property bool showMedia: SettingsStore.boolValue(
            "dashboard", "showMedia", true)
        readonly property bool showSystem: SettingsStore.boolValue(
            "dashboard", "showSystem", true) || !showMedia
        // Off by default: the strip repeats what Controls already shows.
        readonly property bool showQuickStrip: SettingsStore.boolValue(
            "dashboard", "showQuickStrip", false)
    }

    readonly property QtObject notifications: QtObject {
        readonly property bool enabled: true
        readonly property bool showPopups: SettingsStore.boolValue(
            "notifications", "showPopups", true)
        readonly property bool allowCriticalAlerts: SettingsStore.boolValue(
            "notifications", "allowCriticalAlerts", true)
        readonly property int timeout: SettingsStore.numberValue(
            "notifications", "timeout", 5000, 2000, 10000)
        readonly property int criticalTimeout: SettingsStore.numberValue(
            "notifications", "criticalTimeout", 9000, 4000, 15000)
        readonly property int historyLimit: SettingsStore.numberValue(
            "notifications", "historyLimit", 50, 20, 100)
        readonly property bool doNotDisturb: SettingsStore.boolValue(
            "notifications", "doNotDisturb", false)
        readonly property int width: root.island.expandedWidth
        readonly property int height: 440
        // Native island cards: three spring-stacked rows plus a compact
        // overflow chip. Geometry is shared with the Rust engine via the
        // notification bridge so QML and native agree on slot spacing.
        readonly property int cardHeight: 74
        readonly property int cardGap: 8
        readonly property int stackMax: 3
    }

    readonly property QtObject displays: QtObject {
        readonly property string islandPolicy: {
            const candidate = SettingsStore.value("displays", "islandPolicy", "all")
            return SettingsStore.validIslandPolicies.indexOf(candidate) >= 0
                ? candidate : "all"
        }
        readonly property string primaryMonitor: {
            const candidate = SettingsStore.value("displays", "primaryMonitor", "auto")
            return typeof candidate === "string"
                && /^(auto|[A-Za-z0-9._:-]+)$/.test(candidate)
                ? candidate : "auto"
        }
    }

    readonly property QtObject media: QtObject {
        readonly property bool enabled: SettingsStore.boolValue(
            "media", "enabled", true)
        readonly property bool preferPlaying: SettingsStore.boolValue(
            "media", "preferPlaying", true)
        readonly property int presentationTimeout: SettingsStore.numberValue(
            "media", "presentationTimeout", 4200, 2000, 10000)
        readonly property string hoverMode: {
            const candidate = SettingsStore.value("media", "hoverMode", "playing")
            return SettingsStore.validMediaHoverModes.indexOf(candidate) >= 0
                ? candidate : "playing"
        }
        readonly property int positionInterval: 1000
    }

    readonly property QtObject capture: QtObject {
        readonly property int width: root.island.expandedWidth
        readonly property int height: 440
        readonly property int shellClearDelay: root.animations.fast
            + root.animations.surfaceMorph + 120
        // Before a region selection: only the Island's focus grab has to go.
        readonly property int selectionDelay: 90
        // After it: the selector has to leave the screen before the capture.
        readonly property int afterSelectionDelay: 120
        readonly property int completionTimeout: 3200
        // Longest a screenshot or recording-preparation helper may run,
        // including an unanswered region selection.
        readonly property int helperTimeout: 120000
    }

    readonly property QtObject session: QtObject {
        // Time for the power menu to fade before the action runs.
        readonly property int shellClearDelay: 260
    }

    readonly property QtObject settings: QtObject {
        readonly property int width: root.island.expandedWidth
        readonly property int height: 500
    }

    readonly property QtObject shortcuts: QtObject {
        readonly property bool managed: SettingsStore.boolValue(
            "shortcuts", "managed", false)
        readonly property bool launcher: SettingsStore.boolValue(
            "shortcuts", "launcher", true)
        readonly property bool clipboard: SettingsStore.boolValue(
            "shortcuts", "clipboard", true)
        readonly property bool settings: SettingsStore.boolValue(
            "shortcuts", "settings", true)
        readonly property bool notifications: SettingsStore.boolValue(
            "shortcuts", "notifications", true)
        readonly property bool wallpaper: SettingsStore.boolValue(
            "shortcuts", "wallpaper", true)
        readonly property bool controlCenter: SettingsStore.boolValue(
            "shortcuts", "controlCenter", true)
        readonly property bool lock: SettingsStore.boolValue(
            "shortcuts", "lock", true)
        readonly property bool regionScreenshot: SettingsStore.boolValue(
            "shortcuts", "regionScreenshot", true)
        readonly property bool regionRecording: SettingsStore.boolValue(
            "shortcuts", "regionRecording", true)
    }

    readonly property QtObject wallpaper: QtObject {
        readonly property string target: {
            const candidate = SettingsStore.value("wallpaper", "target", "current")
            return SettingsStore.validWallpaperTargets.indexOf(candidate) >= 0
                ? candidate : "current"
        }
        readonly property string scheme: {
            const candidate = SettingsStore.value("wallpaper", "scheme",
                "scheme-content")
            return SettingsStore.validSchemes.indexOf(candidate) >= 0
                ? candidate : "scheme-content"
        }
        // The only wallpaper folder (native wallpaper::roots).
        readonly property var directories: ["Pictures/Wallpapers"]
        readonly property string transition: {
            const candidate = SettingsStore.value("wallpaper", "transition", "random")
            return SettingsStore.validWallpaperTransitions.indexOf(candidate) >= 0
                ? candidate : "random"
        }
        readonly property real transitionDuration: SettingsStore.numberValue(
            "wallpaper", "transitionDuration", 0.9, 0.3, 2.5)
    }

    readonly property QtObject externalThemes: QtObject {
        // Hyprlock is the one opt-in theme export.
        readonly property bool exportEnabled: true
        readonly property bool hyprlockEnabled: SettingsStore.boolValue(
            "externalThemes", "hyprlock", false)
    }

    // Night light: warmer screen colours through hyprsunset. "auto" follows
    // sunset and sunrise (from the weather location, else 19:00 to 07:00).
    readonly property QtObject nightLight: QtObject {
        readonly property string mode: {
            const candidate = SettingsStore.value("nightLight", "mode", "off")
            return SettingsStore.validNightLightModes.indexOf(candidate) >= 0
                ? candidate : "off"
        }
        readonly property int temperature: Math.round(SettingsStore.numberValue(
            "nightLight", "temperature", 4000, 2500, 5500))
    }

    readonly property QtObject weather: QtObject {
        readonly property bool enabled: true
        readonly property string locationName: {
            const candidate = SettingsStore.value("weather", "locationName", "")
            return typeof candidate === "string" ? candidate.trim() : ""
        }
        readonly property real latitude: coordinate("latitude", -90, 90)
        readonly property real longitude: coordinate("longitude", -180, 180)
        readonly property string temperatureUnit: "celsius"
        readonly property int refreshInterval: 1200000
        readonly property int requestTimeout: 8

        function coordinate(key: string, minimum: real, maximum: real): real {
            const stored = SettingsStore.value("weather", key, "")
            if ((typeof stored !== "number" && typeof stored !== "string")
                    || (typeof stored === "string" && stored.trim().length === 0))
                return NaN
            const numeric = Number(stored)
            return Number.isFinite(numeric) && numeric >= minimum
                && numeric <= maximum ? numeric : NaN
        }
    }
}
