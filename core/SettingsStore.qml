pragma Singleton
import QtCore
import QtQuick
import Quickshell.Io

QtObject {
    id: root

    property var values: ({})
    property bool loaded: false
    property string errorMessage: ""
    // True while settings.json exists but cannot be read or parsed. Saving
    // then would replace every stored preference with the in-memory defaults,
    // so writes wait until a copy of the unreadable file has been made.
    property bool savesBlocked: false
    property string unreadableBackup: ""
    // Writes are coalesced: a dragged slider changes a value on every step,
    // and each write would also echo back through the file watcher.
    property bool savePending: false
    readonly property int saveDelay: 250
    // Text of the last write; the watcher's reload of it is ignored.
    property string lastWrittenText: ""

    readonly property var validModes: ["dark", "light"]
    readonly property var validMaterials: ["solid", "glass"]
    readonly property var validSchemes: [
        "scheme-content", "scheme-tonal-spot", "scheme-vibrant",
        "scheme-monochrome", "scheme-expressive", "scheme-fidelity",
        "scheme-fruit-salad", "scheme-neutral", "scheme-rainbow"
    ]
    readonly property var themePresetColors: [
        "#7c3aed", "#0284c7", "#059669", "#d97706", "#e11d48"
    ]
    readonly property var validMotionSpeeds: ["quick", "balanced", "calm"]
    readonly property var validDensities: ["compact", "balanced", "airy"]
    readonly property var validCornerStyles: ["subtle", "balanced", "round"]
    readonly property var validIslandStyles: ["floating", "attached"]
    readonly property var validMediaHoverModes: ["hidden", "playing", "available"]
    readonly property var validWallpaperTargets: ["current", "all"]
    readonly property var validWallpaperTransitions: [
        "fade", "slide", "wipe", "wave", "expand", "contract",
        "spotlight", "random"
    ]
    readonly property var validIslandPolicies: ["all", "focused", "primary"]
    readonly property var validNightLightModes: ["off", "on", "auto"]
    readonly property var validRestIslandItems: [
        "PowerProfile", "Weather"
    ]
    readonly property var validHoverIslandItems: [
        "Workspaces", "Clock", "Media", "Audio", "Network",
        "Bluetooth", "KeepAwake", "Battery"
    ]

    function value(section: string, key: string, fallback): var {
        const group = values?.[section]
        return group && group[key] !== undefined ? group[key] : fallback
    }

    function boolValue(section: string, key: string, fallback: bool): bool {
        const stored = value(section, key, fallback)
        return typeof stored === "boolean" ? stored : fallback
    }

    function numberValue(section: string, key: string, fallback: real,
            minimum: real, maximum: real): real {
        const stored = Number(value(section, key, fallback))
        return Number.isFinite(stored)
            ? Math.max(minimum, Math.min(maximum, stored)) : fallback
    }

    function stringListValue(section: string, key: string, fallback,
            allowedValues): var {
        const stored = value(section, key, fallback)
        if (!Array.isArray(stored))
            return fallback.slice()
        const result = []
        for (const candidate of stored) {
            if (typeof candidate === "string"
                    && allowedValues.indexOf(candidate) >= 0
                    && result.indexOf(candidate) < 0)
                result.push(candidate)
        }
        return result
    }

    function setValue(section: string, key: string, nextValue): void {
        const updated = JSON.parse(JSON.stringify(values || {}))
        if (!updated[section] || typeof updated[section] !== "object")
            updated[section] = {}
        updated[section][key] = nextValue
        values = updated
        save()
    }

    function setValidatedValue(section: string, key: string, nextValue,
            allowedValues): bool {
        if (allowedValues.indexOf(nextValue) < 0)
            return false
        setValue(section, key, nextValue)
        return true
    }

    function setAppearanceMode(mode: string): bool {
        if (validModes.indexOf(mode) < 0)
            return false
        setValue("appearance", "mode", mode)
        return true
    }

    function setMaterial(material: string): bool {
        return setValidatedValue("appearance", "material", material,
            validMaterials)
    }

    function setSurfaceOpacity(opacity: real): void {
        setValue("appearance", "surfaceOpacity",
            Math.round(Math.max(0.72, Math.min(1, opacity)) * 100) / 100)
    }

    function normalizedThemeColor(color): string {
        if (typeof color !== "string"
                || !/^#[0-9a-fA-F]{6}$/.test(color))
            return ""
        return color.toLowerCase()
    }

    function setThemeSourceWallpaper(): void {
        setValue("appearance", "themeSourceMode", "wallpaper")
    }

    function setThemeSourceColor(color: string, rememberCustom: bool): bool {
        const normalized = normalizedThemeColor(color)
        if (!normalized)
            return false
        const updated = JSON.parse(JSON.stringify(values || {}))
        if (!updated.appearance || typeof updated.appearance !== "object")
            updated.appearance = {}
        updated.appearance.themeSourceMode = "color"
        updated.appearance.themeSourceColor = normalized
        if (rememberCustom && themePresetColors.indexOf(normalized) < 0) {
            const stored = Array.isArray(updated.appearance.customThemeColors)
                ? updated.appearance.customThemeColors : []
            const recent = stored.map(normalizedThemeColor).filter(candidate =>
                candidate && candidate !== normalized)
            recent.push(normalized)
            updated.appearance.customThemeColors = recent.slice(-5)
        }
        values = updated
        save()
        return true
    }

    // Compatibility for callers from older packaged UI code. The old accent
    // override is now a Matugen theme source rather than a primary-only patch.
    function setAccentOverride(color: string): bool {
        return setThemeSourceColor(color, false)
    }

    function clearAccentOverride(): void {
        setThemeSourceWallpaper()
    }

    function setReducedMotion(enabled: bool): void {
        setValue("appearance", "reducedMotion", enabled)
    }

    function setBlurOffOnBattery(enabled: bool): void {
        setValue("appearance", "blurOffOnBattery", enabled)
    }

    function setMotionSpeed(speed: string): bool {
        return setValidatedValue("appearance", "motionSpeed", speed,
            validMotionSpeeds)
    }

    function setDensity(density: string): bool {
        return setValidatedValue("appearance", "density", density,
            validDensities)
    }

    function setCornerStyle(style: string): bool {
        return setValidatedValue("appearance", "cornerStyle", style,
            validCornerStyles)
    }

    function setIslandStyle(style: string): bool {
        return setValidatedValue("appearance", "islandStyle", style,
            validIslandStyles)
    }

    function setClock24Hour(enabled: bool): void {
        setValue("appearance", "use24HourClock", enabled)
    }

    function setIslandMetric(metric: string, nextValue: real): bool {
        const bounds = ({
            topMargin: [0, 16], reservedSpace: [26, 52],
            dormantWidth: [150, 320], hoverWidth: [470, 760],
            expandedWidth: [620, 900], expandedScale: [80, 120],
            restHeightIncrease: [0, 32], hoverHeightIncrease: [0, 32],
            restItemSpacing: [2, 18], hoverItemSpacing: [2, 20],
            hoverEdgePadding: [8, 48], autoHideDelay: [500, 10000],
            borderThickness: [1, 4]
        })
        const range = bounds[metric]
        const numeric = Number(nextValue)
        if (!range || !Number.isFinite(numeric))
            return false
        setValue("island", metric,
            Math.round(Math.max(range[0], Math.min(range[1], numeric))))
        return true
    }

    function setIslandItemVisible(context: string, item: string,
            enabled: bool): bool {
        const allowed = context === "rest" ? validRestIslandItems
            : context === "hover" ? validHoverIslandItems : []
        if (allowed.indexOf(item) < 0)
            return false
        const fallback = context === "rest" ? validRestIslandItems
            : validHoverIslandItems
        const current = stringListValue("island", context + "ItemOrder",
            fallback, allowed)
        const next = current.filter(candidate => candidate !== item)
        if (enabled)
            next.push(item)
        return setIslandItemOrder(context, next)
    }

    function setIslandItemOrder(context: string, order): bool {
        const allowed = context === "rest" ? validRestIslandItems
            : context === "hover" ? validHoverIslandItems : []
        if (!Array.isArray(order) || allowed.length === 0)
            return false
        const validated = []
        for (const candidate of order) {
            if (typeof candidate !== "string"
                    || allowed.indexOf(candidate) < 0
                    || validated.indexOf(candidate) >= 0)
                return false
            validated.push(candidate)
        }
        setValue("island", context + "ItemOrder", validated)
        return true
    }

    function setIslandAutoHide(enabled: bool): void {
        setValue("island", "autoHide", enabled)
    }

    function setIslandRevealLip(enabled: bool): void {
        setValue("island", "showRevealLip", enabled)
    }

    function setIslandBorderEnabled(enabled: bool): void {
        setValue("island", "borderEnabled", enabled)
    }

    function setExpandedItemBordersEnabled(enabled: bool): void {
        setValue("island", "expandedItemBordersEnabled", enabled)
    }

    function setIslandContentSync(context: string, enabled: bool): bool {
        if (["rest", "hover"].indexOf(context) < 0)
            return false
        const textKey = context + "TextScale"
        const iconKey = context + "IconScale"
        const updated = JSON.parse(JSON.stringify(values || {}))
        if (!updated.island || typeof updated.island !== "object")
            updated.island = {}
        updated.island[context + "ScaleSynced"] = enabled
        if (enabled) {
            const shared = numberValue("island", textKey, 100, 80, 130)
            updated.island[textKey] = shared
            updated.island[iconKey] = shared
        }
        values = updated
        save()
        return true
    }

    function setIslandContentScale(context: string, channel: string,
            percentage: real): bool {
        if (["rest", "hover", "expanded"].indexOf(context) < 0
                || ["text", "icon"].indexOf(channel) < 0)
            return false
        const numeric = Number(percentage)
        if (!Number.isFinite(numeric))
            return false
        const bounded = Math.round(Math.max(80, Math.min(130, numeric)))
        const updated = JSON.parse(JSON.stringify(values || {}))
        if (!updated.island || typeof updated.island !== "object")
            updated.island = {}
        updated.island[context + (channel === "text"
            ? "TextScale" : "IconScale")] = bounded
        if (context !== "expanded"
                && boolValue("island", context + "ScaleSynced", true))
            updated.island[context + (channel === "text"
                ? "IconScale" : "TextScale")] = bounded
        values = updated
        save()
        return true
    }

    function resetIslandAndMotion(): void {
        const updated = JSON.parse(JSON.stringify(values || {}))
        delete updated.island
        if (updated.appearance) {
            delete updated.appearance.motionSpeed
            delete updated.appearance.density
            delete updated.appearance.cornerStyle
            delete updated.appearance.islandStyle
            delete updated.appearance.reducedMotion
            if (Object.keys(updated.appearance).length === 0)
                delete updated.appearance
        }
        values = updated
        save()
    }

    function setIdleManaged(enabled: bool): void {
        setValue("idle", "managed", enabled)
    }

    function setIdleMetric(metric: string, nextValue: real): bool {
        const bounds = ({
            dimMinutes: [1, 999], lockMinutes: [1, 999],
            displayOffMinutes: [1, 999], suspendMinutes: [1, 999],
            hibernateMinutes: [1, 999], dimPercent: [5, 90]
        })
        const range = bounds[metric]
        const numeric = Number(nextValue)
        if (!range || !Number.isFinite(numeric))
            return false
        const updated = JSON.parse(JSON.stringify(values || {}))
        if (!updated.idle || typeof updated.idle !== "object")
            updated.idle = {}
        updated.idle[metric] = Math.round(Math.max(range[0],
            Math.min(range[1], numeric)))
        const keys = ["dimMinutes", "lockMinutes", "displayOffMinutes",
            "suspendMinutes", "hibernateMinutes"]
        const defaults = [5, 10, 12, 30, 90]
        const selected = keys.indexOf(metric)
        if (selected >= 0) {
            const stages = keys.map((key, index) =>
                Number(updated.idle[key] ?? defaults[index]))
            for (let index = selected - 1; index >= 0; --index)
                stages[index] = Math.min(stages[index], stages[index + 1])
            for (let index = selected + 1; index < stages.length; ++index)
                stages[index] = Math.max(stages[index], stages[index - 1])
            keys.forEach((key, index) => updated.idle[key] = stages[index])
        }
        values = updated
        save()
        return true
    }

    function setNightLightMode(mode: string): bool {
        return setValidatedValue("nightLight", "mode", mode, validNightLightModes)
    }

    function setNightLightTemperature(kelvin: real): bool {
        const numeric = Number(kelvin)
        if (!Number.isFinite(numeric))
            return false
        setValue("nightLight", "temperature",
            Math.round(Math.max(2500, Math.min(5500, numeric)) / 100) * 100)
        return true
    }

    function setSaverEffects(enabled: bool): void {
        setValue("idle", "saverEffects", enabled)
    }

    function resetIdlePolicy(): void {
        const updated = JSON.parse(JSON.stringify(values || {}))
        delete updated.idle
        values = updated
        save()
    }

    function setCloseUnusedApps(enabled: bool): void {
        setValue("apps", "closeUnused", enabled)
    }

    function setAppGraceMinutes(minutes: real): bool {
        const numeric = Number(minutes)
        if (!Number.isFinite(numeric))
            return false
        setValue("apps", "graceMinutes",
            Math.round(Math.max(2, Math.min(120, numeric))))
        return true
    }

    function resetApps(): void {
        resetSection("apps")
    }

    function setIslandMonitorPolicy(policy: string): bool {
        return setValidatedValue("displays", "islandPolicy", policy,
            validIslandPolicies)
    }

    function setPrimaryMonitor(monitorName: string): bool {
        if (typeof monitorName !== "string"
                || !/^(auto|[A-Za-z0-9._:-]+)$/.test(monitorName))
            return false
        setValue("displays", "primaryMonitor", monitorName)
        return true
    }

    function resetDisplays(): void {
        resetSection("displays")
    }

    function setNotificationToggle(key: string, enabled: bool): bool {
        if (["showPopups", "allowCriticalAlerts", "doNotDisturb"]
                .indexOf(key) < 0)
            return false
        setValue("notifications", key, enabled)
        return true
    }

    function setNotificationDuration(key: string, milliseconds: real): bool {
        const bounds = ({ timeout: [2000, 10000], criticalTimeout: [4000, 15000] })
        const range = bounds[key]
        const numeric = Number(milliseconds)
        if (!range || !Number.isFinite(numeric))
            return false
        setValue("notifications", key, Math.round(Math.max(range[0],
            Math.min(range[1], numeric)) / 1000) * 1000)
        return true
    }

    function setNotificationHistoryLimit(limit: real): bool {
        const numeric = Number(limit)
        if (!Number.isFinite(numeric))
            return false
        setValue("notifications", "historyLimit",
            Math.round(Math.max(20, Math.min(100, numeric))))
        return true
    }

    function resetNotifications(): void {
        resetSection("notifications")
    }

    readonly property var soundToggles: ["enabled", "notifications", "critical",
        "capture", "charger", "battery", "volumeKeys", "lock", "login",
        "devices", "errors"]

    function setSoundToggle(key: string, enabled: bool): bool {
        if (soundToggles.indexOf(key) < 0)
            return false
        setValue("sounds", key, enabled)
        return true
    }

    function setSoundVolume(level: real): bool {
        const numeric = Number(level)
        if (!Number.isFinite(numeric))
            return false
        setValue("sounds", "volume",
            Math.round(Math.max(0.1, Math.min(1, numeric)) * 20) / 20)
        return true
    }

    function resetSounds(): void {
        resetSection("sounds")
    }

    function setMediaToggle(key: string, enabled: bool): bool {
        if (["enabled", "preferPlaying"].indexOf(key) < 0)
            return false
        setValue("media", key, enabled)
        return true
    }

    function setMediaPresentationTimeout(milliseconds: real): bool {
        const numeric = Number(milliseconds)
        if (!Number.isFinite(numeric))
            return false
        setValue("media", "presentationTimeout", Math.round(Math.max(2000,
            Math.min(10000, numeric)) / 1000) * 1000)
        return true
    }

    function setMediaHoverMode(mode: string): bool {
        return setValidatedValue("media", "hoverMode", mode,
            validMediaHoverModes)
    }

    function resetMedia(): void {
        resetSection("media")
    }

    function setWallpaperTarget(target: string): bool {
        return setValidatedValue("wallpaper", "target", target,
            validWallpaperTargets)
    }

    function setWallpaperTransition(transition: string): bool {
        return setValidatedValue("wallpaper", "transition", transition,
            validWallpaperTransitions)
    }

    function setWallpaperTransitionDuration(duration: real): bool {
        const numeric = Number(duration)
        if (!Number.isFinite(numeric))
            return false
        // Store a stable tenth-second value so swww never sees unbounded UI noise.
        setValue("wallpaper", "transitionDuration", Math.round(
            Math.max(0.3, Math.min(2.5, numeric)) * 10) / 10)
        return true
    }

    function resetWallpaper(): void {
        const updated = JSON.parse(JSON.stringify(values || {}))
        const scheme = updated.wallpaper?.scheme
        if (scheme === undefined)
            delete updated.wallpaper
        else
            updated.wallpaper = ({ scheme: scheme })
        values = updated
        save()
    }

    function setDashboardSection(section: string, enabled: bool): bool {
        if (["showHero", "showMedia", "showSystem", "showQuickStrip"]
                .indexOf(section) < 0)
            return false
        if (!enabled && ((section === "showMedia"
                && !boolValue("dashboard", "showSystem", true))
                || (section === "showSystem"
                    && !boolValue("dashboard", "showMedia", true))))
            return false
        setValue("dashboard", section, enabled)
        return true
    }

    function resetDashboard(): void {
        resetSection("dashboard")
    }

    function setWeatherLocation(locationName: string, latitude,
            longitude): bool {
        const name = typeof locationName === "string"
            ? locationName.trim() : ""
        const latitudeNumber = Number(latitude)
        const longitudeNumber = Number(longitude)
        if (name.length === 0 || name.length > 100
                || !Number.isFinite(latitudeNumber)
                || latitudeNumber < -90 || latitudeNumber > 90
                || !Number.isFinite(longitudeNumber)
                || longitudeNumber < -180 || longitudeNumber > 180)
            return false
        const updated = JSON.parse(JSON.stringify(values || {}))
        updated.weather = ({
            locationName: name,
            latitude: latitudeNumber,
            longitude: longitudeNumber
        })
        values = updated
        save()
        return true
    }

    function clearWeatherLocation(): void {
        resetSection("weather")
    }

    function setShortcutsManaged(enabled: bool): void {
        setValue("shortcuts", "managed", enabled)
    }

    function setShortcutEnabled(action: string, enabled: bool): bool {
        if (["launcher", "clipboard", "settings", "notifications",
                "wallpaper", "controlCenter", "lock", "regionScreenshot",
                "regionRecording"].indexOf(action) < 0)
            return false
        setValue("shortcuts", action, enabled)
        return true
    }

    function resetShortcuts(): void {
        resetSection("shortcuts")
    }

    function resetSection(section: string): void {
        const updated = JSON.parse(JSON.stringify(values || {}))
        if (updated[section] === undefined)
            return
        delete updated[section]
        values = updated
        save()
    }

    function setWallpaperPaletteEnabled(enabled: bool): void {
        setValue("appearance", "wallpaperPaletteEnabled", enabled)
    }

    function setScheme(scheme: string): bool {
        if (validSchemes.indexOf(scheme) < 0)
            return false
        setValue("wallpaper", "scheme", scheme)
        return true
    }

    function setExternalTheme(target: string, enabled: bool): bool {
        if (["hyprland", "hyprlock", "gtk", "qt", "kitty"]
                .indexOf(target) < 0)
            return false
        setValue("externalThemes", target, enabled)
        return true
    }

    function save(): void {
        if (!loaded || savesBlocked)
            return
        savePending = true
        saveTimer.restart()
    }

    // Write a pending change now (also used before shutdown and by tests).
    function flush(): void {
        saveTimer.stop()
        if (!savePending || !loaded || savesBlocked)
            return
        savePending = false
        lastWrittenText = JSON.stringify(values, null, 2)
        settingsFile.setText(lastWrittenText)
    }

    // FileView paths are QUrls ("file:///..."); commands such as cp need a
    // plain local path. Decode any percent-escapes as well.
    function localPath(value: string): string {
        let path = String(value || "")
        if (path.indexOf("file://") === 0)
            path = decodeURIComponent(path.substring(7))
        return path
    }

    // Preserve an unreadable settings file before anything can overwrite it.
    function quarantine(reason: string): void {
        savesBlocked = true
        errorMessage = reason + "; changes are not being saved yet"
        if (backupProcess.running)
            return
        const stamp = new Date().toISOString().replace(/[:.]/g, "-")
        const source = localPath(settingsFile.path)
        unreadableBackup = source + ".unreadable-" + stamp
        backupProcess.command = ["cp", "-p", "--", source, unreadableBackup]
        backupProcess.running = true
    }

    function load(raw: string): void {
        // The watcher reports our own writes too; reparsing them would only
        // replace every value with an identical copy and re-run all bindings.
        if (loaded && !savesBlocked && raw === lastWrittenText)
            return
        // An external edit wins over a change that was not yet written.
        saveTimer.stop()
        savePending = false
        try {
            const parsed = JSON.parse(raw)
            // Legacy releases wrapped the section map in { version, settings }.
            values = parsed?.settings && typeof parsed.settings === "object"
                ? parsed.settings
                : (parsed && typeof parsed === "object" ? parsed : ({}))
            errorMessage = ""
            savesBlocked = false
        } catch (error) {
            values = ({})
            console.warn("Minimal SettingsStore:", error)
            quarantine("Settings file is not valid JSON")
        }
        loaded = true
    }

    property Timer saveTimer: Timer {
        interval: root.saveDelay
        repeat: false
        onTriggered: root.flush()
    }

    // Read the file before anything binds to the store. FileView otherwise
    // reads it in the background, so the shell's first frames ran on the
    // defaults: the Island was built as Solid and rebuilt as Glass a moment
    // later, and Hyprland faded the discarded one out, a ghost Island at
    // every shell start (sizes and the reserved space jumped too). With
    // blockLoading, text() reads at once and emits loaded/loadFailed itself.
    Component.onCompleted: {
        const raw = settingsFile.text()
        if (!loaded && raw.length > 0)
            load(raw)
    }

    Component.onDestruction: flush()

    property Process backupProcess: Process {
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                root.savesBlocked = false
                root.errorMessage = "Settings file was unreadable; a copy was saved to "
                    + root.unreadableBackup
                // Replace the broken file with valid JSON so the next start
                // does not make another copy.
                root.save()
            } else {
                root.errorMessage = "Settings file is unreadable and could not be"
                    + " backed up; changes will not be saved until it is fixed"
                console.warn("Minimal SettingsStore: backup of unreadable settings failed")
            }
        }
    }

    property FileView settingsFile: FileView {
        path: StandardPaths.writableLocation(StandardPaths.GenericConfigLocation)
            + "/minimal/settings.json"
        blockLoading: true
        blockWrites: true
        atomicWrites: true
        watchChanges: true
        printErrors: false
        onLoaded: root.load(text())
        onFileChanged: reload()
        onLoadFailed: error => {
            root.loaded = true
            if (error !== FileViewError.FileNotFound) {
                console.warn("Minimal SettingsStore:",
                    FileViewError.toString(error))
                root.quarantine("Settings could not be loaded")
            } else {
                root.savesBlocked = false
            }
        }
        onSaveFailed: error => {
            root.errorMessage = "Settings could not be saved"
            console.warn("Minimal SettingsStore:",
                FileViewError.toString(error))
        }
    }
}