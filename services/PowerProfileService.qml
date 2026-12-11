pragma Singleton
import QtQuick
import "../core"
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

QtObject {
    id: root

    readonly property int profile: PowerProfiles.profile
    // Quickshell reports Balanced when no profile service exists at all, so
    // scripts/power-profiles.sh says whether one answers, and why
    // Performance is missing when it is.
    property bool serviceRunning: true
    property string backend: ""
    property string unavailableReason: ""
    property real statusCheckedAt: 0
    readonly property bool performanceAvailable: available
        && PowerProfiles.hasPerformanceProfile
    readonly property bool available: serviceRunning
        && (profile === PowerProfile.PowerSaver
            || profile === PowerProfile.Balanced || profile === PowerProfile.Performance)
    // One line for a greyed chooser: no service, or no Performance mode.
    readonly property string hint: !serviceRunning ? unavailableReason
        : !PowerProfiles.hasPerformanceProfile ? unavailableReason : ""
    readonly property string profileName: nameFor(profile)
    readonly property string profileId: idFor(profile)
    readonly property string icon: iconFor(profile)
    readonly property real visualLevel: levelFor(profile)
    readonly property bool degraded:
        PowerProfiles.degradationReason !== PerformanceDegradationReason.None
    property bool eventsEnabled: false
    readonly property var options: [
        { id: "power-saver", name: "Power saver", icon: iconFor(PowerProfile.PowerSaver),
            available: available },
        { id: "balanced", name: "Balanced", icon: iconFor(PowerProfile.Balanced),
            available: available },
        { id: "performance", name: "Performance", icon: iconFor(PowerProfile.Performance),
            available: performanceAvailable }
    ]

    signal profileSelected(real level, string profileName)

    property IpcHandler powerIpc: IpcHandler {
        target: "power"

        function cycle(): string {
            return root.cycleProfile()
        }
    }

    function idFor(value): string {
        if (value === PowerProfile.PowerSaver)
            return "power-saver"
        if (value === PowerProfile.Performance)
            return "performance"
        return "balanced"
    }

    function nameFor(value): string {
        if (value === PowerProfile.PowerSaver)
            return "Power saver"
        if (value === PowerProfile.Performance)
            return "Performance"
        return "Balanced"
    }

    function iconFor(value): string {
        if (value === PowerProfile.PowerSaver)
            return Icons.leaf
        if (value === PowerProfile.Performance)
            return Icons.zap
        return Icons.gauge
    }

    function levelFor(value): real {
        if (value === PowerProfile.PowerSaver)
            return 0.28
        if (value === PowerProfile.Performance)
            return 1
        return 0.62
    }

    function setProfile(value): void {
        if (!available)
            return
        if (value === PowerProfile.Performance && !performanceAvailable)
            return
        if (value === PowerProfile.PowerSaver || value === PowerProfile.Balanced
                || value === PowerProfile.Performance)
            PowerProfiles.profile = value
    }

    function setProfileId(id: string): void {
        if (id === "power-saver")
            setProfile(PowerProfile.PowerSaver)
        else if (id === "balanced")
            setProfile(PowerProfile.Balanced)
        else if (id === "performance")
            setProfile(PowerProfile.Performance)
    }

    function cycleProfile(): string {
        if (!available)
            return "POWER_PROFILE_UNAVAILABLE"

        if (profile === PowerProfile.PowerSaver)
            setProfile(PowerProfile.Balanced)
        else if (profile === PowerProfile.Balanced && performanceAvailable)
            setProfile(PowerProfile.Performance)
        else
            setProfile(PowerProfile.PowerSaver)

        return "POWER_PROFILE_CYCLE_SUCCESS"
    }

    property Connections profileEvents: Connections {
        target: PowerProfiles
        function onProfileChanged(): void {
            if (root.eventsEnabled)
                root.profileSelected(root.visualLevel, root.profileName)
        }
    }

    // What Power saver does that you can see: the screen dims and window
    // animations pause (Settings → Power → Power saver effects). Any other
    // mode, or turning the setting off, undoes it.
    readonly property bool saverEffectsActive: Config.idle.saverEffects
        && profile === PowerProfile.PowerSaver
    onSaverEffectsActiveChanged: if (eventsEnabled) applySaverEffects()
    // A session that starts in Power saver pauses animations too (the
    // brightness is left as the session starts).
    onEventsEnabledChanged: if (eventsEnabled) saverEffectsProcess.request(saverEffectsActive)
    function applySaverEffects(): void {
        const active = saverEffectsActive
        BrightnessService.applyPowerSaver(active)
        saverEffectsProcess.request(active)
    }
    property Process saverEffectsProcess: Process {
        property string pending: ""
        function request(active: bool): void {
            pending = active ? "on" : "off"
            if (!running)
                launch()
        }
        function launch(): void {
            command = [Quickshell.shellDir + "/scripts/power-saver-effects.sh", pending]
            pending = ""
            running = true
        }
        onExited: code => {
            if (code !== 0)
                console.warn("Minimal: could not apply the power saver effects")
            if (pending !== "")
                launch()
        }
    }

    // Read the service status at most every 20 s; the chooser calls this
    // when it comes on screen, so installing the service shows up there.
    function refreshStatus(): void {
        const now = Date.now()
        if (statusQuery.running || now - statusCheckedAt < 20000)
            return
        statusCheckedAt = now
        statusQuery.running = true
    }

    function applyStatus(text: string): void {
        const values = {}
        for (const line of String(text || "").split("\n")) {
            const split = line.indexOf("=")
            if (split > 0)
                values[line.slice(0, split)] = line.slice(split + 1)
        }
        // "unknown" (no busctl): keep trusting Quickshell.
        if (values.service === "yes" || values.service === "no")
            serviceRunning = values.service === "yes"
        backend = values.backend || ""
        unavailableReason = values.reason || ""
    }

    property Process statusQuery: Process {
        command: [Quickshell.shellDir + "/scripts/power-profiles.sh", "status"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyStatus(text)
        }
    }

    // One-shot: flips eventsEnabled on and does the first status read.
    // After that the PowerProfileChooser calls refreshStatus() on visible,
    // so the steady-state poll is not needed.
    property Timer startupGuard: Timer {
        interval: 900
        repeat: false
        running: !root.eventsEnabled
        onTriggered: {
            root.eventsEnabled = true
            root.refreshStatus()
        }
    }
}
