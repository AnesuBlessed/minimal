pragma Singleton
import QtCore
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

QtObject {
    id: root

    property bool available: false
    property bool monitorAvailable: false
    property bool initialized: false
    property bool eventsEnabled: false
    property int percentage: 0
    property string deviceName: "Display"
    property string deviceId: ""
    property int rawValue: 0
    property int maximumRawValue: 0
    property string managedOperation: ""
    property double managedOperationAt: 0
    property int managedTarget: -1
    property string managedMarker: ""
    property string lastConsumedMarker: ""

    readonly property real level: percentage / 100

    signal brightnessChanged(real level, string deviceName)

    function managedOperationIsCurrent(value: int): bool {
        const age = Date.now() - managedOperationAt
        const matches = managedOperation.length > 0 && age >= 0 && age < 3000
            && managedTarget >= 0 && Math.abs(value - managedTarget) <= 1
        if (matches) {
            // Consume exactly one matching change; later manual adjustments
            // must remain visible even while the marker file is still fresh.
            lastConsumedMarker = managedMarker
            managedOperation = ""
            managedTarget = -1
        }
        return matches
    }

    function loadManagedOperation(raw: string): void {
        const parts = raw.trim().split(/\s+/)
        const timestamp = Number(parts[1])
        const target = Number(parts[2])
        const marker = raw.trim()
        const valid = marker !== lastConsumedMarker && parts.length === 3
            && (parts[0] === "dim" || parts[0] === "restore")
            && Number.isFinite(timestamp) && Number.isInteger(target)
            && target >= 0 && target <= 100
        managedMarker = valid ? marker : ""
        managedOperation = valid ? parts[0] : ""
        managedOperationAt = valid ? timestamp * 1000 : 0
        managedTarget = valid ? target : -1
    }

    function parseInfo(text): void {
        const line = text.trim().split("\n")[0]
        const fields = line.split(",")
        if (fields.length < 5)
            return

        const parsedRaw = Number(fields[2])
        const parsedPercentage = Number(fields[3].replace("%", ""))
        const parsedMaximum = Number(fields[4])
        if (!Number.isFinite(parsedRaw) || !Number.isFinite(parsedPercentage)
                || !Number.isFinite(parsedMaximum) || parsedMaximum <= 0)
            return

        const oldPercentage = percentage
        deviceId = fields[0]
        deviceName = fields[0] || "Display"
        rawValue = parsedRaw
        maximumRawValue = parsedMaximum
        percentage = Math.max(0, Math.min(100, Math.round(parsedPercentage)))
        available = true

        // The idle helper marks only its own dim/restore writes, leaving manual
        // and hardware-key brightness changes visible through the island OSD.
        if (initialized && eventsEnabled && oldPercentage !== percentage
                && !managedOperationIsCurrent(percentage))
            brightnessChanged(level, deviceName)
        initialized = true
    }

    function requestRefresh(): void {
        // Reload before querying the device as the marker may have been
        // created after the file watcher started (or alongside the udev event).
        managedOperationFile.reload()
        refreshDebounce.restart()
    }

    function refresh(): void {
        if (!infoQuery.running)
            infoQuery.running = true
    }

    function setBrightness(percent): void {
        if (!available || setQuery.running)
            return
        const clamped = Math.max(1, Math.min(100, Math.round(percent)))
        setQuery.command = ["brightnessctl", "--device", deviceId, "set", clamped + "%"]
        setQuery.running = true
    }

    // Power saver dims the screen; leaving it brings back the brightness
    // from before, unless it was changed in between (then that one stays).
    // These writes are marked like idlectl's, so they show no brightness
    // OSD on top of the power mode's own.
    property int saverRestorePercent: -1
    property int saverTarget: -1
    function applyPowerSaver(active: bool): void {
        if (!available)
            return
        if (active) {
            const target = Config.idle.saverBrightness
            if (percentage <= target || saverRestorePercent > 0)
                return
            saverRestorePercent = percentage
            saverTarget = target
            setManagedBrightness("dim", target)
        } else {
            const restore = saverRestorePercent
            const untouched = Math.abs(percentage - saverTarget) <= 1
            saverRestorePercent = -1
            saverTarget = -1
            if (restore > 0 && untouched)
                setManagedBrightness("restore", restore)
        }
    }
    function setManagedBrightness(operation: string, percent: int): void {
        managedOperation = operation
        managedOperationAt = Date.now()
        managedTarget = percent
        managedMarker = "power " + operation + " " + managedOperationAt
        setBrightness(percent)
    }
    property Timer refreshDebounce: Timer {
        interval: 60
        onTriggered: root.refresh()
    }

    // One-shot: flips eventsEnabled on once.
    property Timer startupGuard: Timer {
        interval: 900
        repeat: false
        running: !root.eventsEnabled
        onTriggered: root.eventsEnabled = true
    }

    // idlectl.sh publishes the managed-brightness marker in the private
    // runtime directory. Without one, use the user's own cache directory:
    // /tmp is world-writable, so another user could create the file the shell
    // then follows. With neither, the marker simply never appears.
    readonly property string runtimeRoot: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR") || ""
        return runtime.length > 0 ? runtime
            : StandardPaths.writableLocation(StandardPaths.CacheLocation)
    }

    property FileView managedOperationFile: FileView {
        path: root.runtimeRoot + "/minimal/idle-brightness"
        watchChanges: true
        blockLoading: true
        preload: true
        printErrors: false
        onLoaded: root.loadManagedOperation(text())
        onFileChanged: reload()
        onLoadFailed: {
            root.managedOperation = ""
            root.managedOperationAt = 0
            root.managedTarget = -1
        }
    }

    property Process infoQuery: Process {
        command: ["brightnessctl", "--machine-readable", "info"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: root.parseInfo(text)
        }

        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0)
                root.available = false
        }
    }

    property Process eventMonitor: Process {
        command: ["udevadm", "monitor", "--kernel", "--subsystem-match=backlight"]
        // Machines without a backlight (desktops, some VMs) do not need a
        // resident udev monitor just to keep reporting that nothing changed.
        running: root.available

        stdout: SplitParser {
            onRead: line => {
                if (line.includes(" change "))
                    root.requestRefresh()
            }
        }

        onStarted: root.monitorAvailable = true
        onExited: (exitCode, exitStatus) => root.monitorAvailable = false
    }

    property Process setQuery: Process {
        running: false
        onExited: (exitCode, exitStatus) => root.requestRefresh()
    }

    Component.onCompleted: refresh()
}
