pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

// Closes desktop apps that stay resident after their last window is gone.
//
// The scanner is scripts/resident-apps.sh: it groups an app with its helpers,
// protects session services and terminal jobs, and only counts a group as
// resident when Hyprland reports no window for any of its processes. The
// service runs it periodically while the setting is on and exposes the same
// snapshot to Settings, where a group can be closed immediately.
QtObject {
    id: root

    property var residentApps: []
    property bool windowsAvailable: true
    property string reason: ""
    property bool busy: false
    property bool enabled: Config.apps.closeUnused
    readonly property bool canAutoScan: enabled && !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
    property string errorMessage: ""
    property string actionMessage: ""
    property string stderrText: ""
    property string lastClosed: ""
    property bool started: false
    property bool quiet: false
    property bool pendingScan: false
    property bool pendingReap: false

    readonly property string helperPath:
        Quickshell.shellDir + "/scripts/resident-apps.sh"
    readonly property int graceMinutes: Config.apps.graceMinutes
    readonly property int eligibleCount: residentApps.filter(app =>
        !app.activity && app.residentSeconds >= graceMinutes * 60).length
    readonly property string statusLabel: busy ? "Checking for resident apps…"
        : !windowsAvailable ? (reason.length > 0 ? reason
            : "The window list is unavailable")
        : reason.length ? "Automatic cleanup paused"
        : residentApps.length === 0 ? "No windowless apps found"
        : residentApps.length + (residentApps.length === 1
            ? " app is still running" : " apps are still running")

    function start(): void {
        if (started)
            return
        started = true
        if (canAutoScan)
            scan(true)
    }

    function refresh(): void {
        scan(false)
    }

    function scan(reap: bool): void {
        if (process.running) {
            pendingScan = true
            pendingReap = pendingReap || reap
            return
        }
        pendingScan = false
        busy = true
        errorMessage = ""
        actionMessage = ""
        process.command = [helperPath, reap && enabled ? "reap" : "list",
            "--grace", String(graceMinutes)]
        process.running = true
    }

    function terminate(group: string): void {
        if (!group || process.running)
            return
        busy = true
        errorMessage = ""
        actionMessage = "Closing…"
        process.command = [helperPath, "terminate", group, "--grace", String(graceMinutes)]
        process.running = true
    }

    function handleOutput(text: string): void {
        let data
        try {
            data = JSON.parse(text)
        } catch (error) {
            quiet = false
            errorMessage = "Resident app scan returned invalid data"
            console.warn("Minimal AppLifecycleService:", errorMessage)
            return
        }
        windowsAvailable = data.windows === true
        reason = String(data.reason || "")
        residentApps = Array.isArray(data.apps) ? data.apps : []
        quiet = windowsAvailable && !reason && Array.isArray(data.apps) && !residentApps.length
        if (Array.isArray(data.closed)) {
            const closed = data.closed.filter(entry => entry.closed)
            const kept = data.closed.filter(entry => !entry.closed)
            if (closed.length > 0) {
                lastClosed = closed.map(entry => entry.name).join(", ")
                actionMessage = "Closed " + lastClosed
                // Keep the automatic decision in the journal: the Island is
                // transient, but "why did my app close?" must be answerable.
                console.info("Minimal: closed unused " + lastClosed)
            } else if (kept.length > 0) {
                actionMessage = "Kept " + kept.map(entry => entry.name)
                    .join(", ") + ": still in use"
            } else if (actionMessage === "Closing…") {
                actionMessage = "That app is already gone"
            }
        }
    }

    // Back off only after an empty scan. A window close immediately restores
    // the normal cadence, as does discovery of any pending grace timer.
    property Connections windowEvents: Connections {
        target: HyprlandService
        function onWindowClosed(): void { root.quiet = false }
    }
    property Timer autoTimer: Timer {
        interval: Config.apps.scanInterval * (root.quiet && root.graceMinutes > 1
            ? (BatteryService.onBattery ? 3 : 2) : 1)
        repeat: true
        running: root.started && root.canAutoScan
        onTriggered: root.scan(true)
    }

    property Process process: Process {
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.handleOutput(text.trim())
        }
        stderr: StdioCollector {
            onStreamFinished: root.stderrText = text.trim()
        }
        onExited: exitCode => {
            root.busy = false
            const detail = root.stderrText
            root.stderrText = ""
            // The helper logs successful closes on stderr too, so stderr is
            // not automatically an error: only a non-zero exit is.
            if (exitCode !== 0) {
                root.quiet = false
                root.errorMessage = detail.length > 0 ? detail
                    : "Resident app scan failed"
                if (detail.length > 0)
                    console.warn("Minimal AppLifecycleService:", detail)
            } else if (detail.length > 0) {
                console.info("Minimal AppLifecycleService:", detail)
            }
            if (root.pendingScan) {
                const reap = root.pendingReap
                root.pendingScan = false
                root.pendingReap = false
                Qt.callLater(() => root.scan(reap))
            }
        }
    }

    Component.onCompleted: start()
}
