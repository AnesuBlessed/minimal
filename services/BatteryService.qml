pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import "../core"

QtObject {
    id: root

    readonly property var batteries: UPower.devices.values.filter(device =>
        device?.ready && device.isLaptopBattery && device.isPresent)
    readonly property var device: batteries[0] || null

    readonly property bool available: batteries.length > 0
    readonly property bool charging: available && batteries.some(device =>
        device.state === UPowerDeviceState.Charging
            || device.state === UPowerDeviceState.PendingCharge)
    // Some firmware keeps reporting a full battery as discharging on AC, with
    // no energy flowing. Against UPower's AC verdict, only believe a
    // discharge that actually draws power (blur saver, power events).
    readonly property bool discharging: available && batteries.some(device =>
        (device.state === UPowerDeviceState.Discharging
            || device.state === UPowerDeviceState.PendingDischarge)
        && (UPower.onBattery || Math.abs(device.changeRate) > 0.01))
    // Some firmware exposes an always-online USB-C source to UPower. Prefer
    // the battery's actual discharge state so source and runtime remain
    // correct on those systems, while retaining UPower as a fallback.
    readonly property bool onBattery: available && (discharging
        || (!charging && UPower.onBattery))
    readonly property bool fullyCharged: available && batteries.every(device =>
        device.state === UPowerDeviceState.FullyCharged)

    readonly property real energy: available
        ? batteries.reduce((total, battery) => total + Math.max(0, battery.energy), 0) : 0
    readonly property real energyCapacity: available
        ? batteries.reduce((total, battery) => total + Math.max(0, battery.energyCapacity), 0) : 0
    readonly property real percentage: {
        if (!available)
            return 0
        if (energyCapacity > 0)
            return Math.max(0, Math.min(1, energy / energyCapacity))
        return batteries.reduce((total, battery) => total + battery.percentage, 0)
            / batteries.length
    }
    readonly property int percentageInt: Math.round(percentage * 100)

    readonly property bool healthAvailable: available && batteries.some(battery =>
        battery.healthSupported && battery.healthPercentage > 0)
    readonly property real healthPercentage: {
        const healthyBatteries = batteries.filter(battery =>
            battery.healthSupported && battery.healthPercentage > 0)
        if (healthyBatteries.length === 0)
            return 0
        return healthyBatteries.reduce((total, battery) =>
            total + battery.healthPercentage, 0) / healthyBatteries.length
    }
    readonly property int healthPercentageInt: Math.round(healthPercentage)
    readonly property string healthLabel: !healthAvailable ? "Unavailable"
        : healthPercentageInt >= 90 ? "Excellent"
        : healthPercentageInt >= 80 ? "Good"
        : healthPercentageInt >= 65 ? "Reduced" : "Service recommended"

    readonly property real chargeRate: available
        ? batteries.reduce((total, battery) =>
            total + Math.max(0, battery.changeRate), 0) : 0
    readonly property string chargeRateLabel: chargeRate > 0
        ? chargeRate.toFixed(1) + " W" : "Unavailable"
    readonly property string capacityLabel: energyCapacity > 0
        ? energyCapacity.toFixed(1) + " Wh" : "Unavailable"
    readonly property string modelLabel: device?.model || "Laptop battery"

    readonly property real timeRemaining: {
        if (!device)
            return 0
        return charging ? device.timeToFull : (onBattery ? device.timeToEmpty : 0)
    }
    readonly property real timeToFull: device ? device.timeToFull : 0
    readonly property real timeToEmpty: device ? device.timeToEmpty : 0
    readonly property string chargeTimeLabel: charging
        ? (formatDuration(timeToFull) || "Calculating") : "Not charging"
    readonly property string emptyTimeLabel: onBattery
        ? (formatDuration(timeToEmpty) || "Calculating") : "On AC power"
    readonly property string timeLabel: formatDuration(timeRemaining)
    readonly property string statusLabel: {
        if (!available)
            return "Unavailable"
        if (fullyCharged)
            return "Fully charged"
        if (charging)
            return timeLabel ? "Charging · " + timeLabel : "Charging"
        if (onBattery)
            return timeLabel ? timeLabel + " remaining" : "On battery"
        return "Plugged in"
    }
    readonly property string sourceLabel: onBattery ? "Battery" : "AC power"
    property bool eventsEnabled: false
    property bool powerStateInitialized: false
    property bool previousOnBattery: false

    signal powerConnected()
    signal powerDisconnected()
    readonly property string icon: {
        if (charging)
            return Icons.batteryCharging
        if (percentageInt <= 10)
            return Icons.batteryWarning
        if (percentageInt <= 25)
            return Icons.batteryLow
        if (percentageInt <= 50)
            return Icons.batteryMedium
        if (percentageInt <= 75)
            return Icons.batteryMedium
        if (percentageInt < 95)
            return Icons.batteryFull
        return Icons.battery
    }

    // Charge history for the Battery page. UPower keeps its own log
    // (/var/lib/upower/history-charge-*.dat, saved about every ten minutes);
    // it is read when the page opens and joined with a sample taken here
    // each minute while the page stays open, so the graph shows the last
    // hours from the first look. Nothing runs while the page is closed.
    readonly property int historyWindow: 3 * 3600
    readonly property int historyBuckets: 72
    property bool historyWanted: false
    property var chargeLog: []
    // Up to historyBuckets charge levels (0..1), oldest first, one per
    // window / buckets seconds; shorter while less history is known.
    property var history: []
    // Change over the last hour in percentage points (NaN when unknown).
    readonly property real hourlyChange: {
        const perHour = Math.round(historyBuckets * 3600 / historyWindow)
        if (history.length <= perHour)
            return NaN
        return (history[history.length - 1] - history[history.length - 1 - perHour]) * 100
    }

    onHistoryWantedChanged: {
        if (historyWanted && available) {
            noteSample()
            historyQuery.running = true
        }
    }

    // UPower's format: "<unix time>\t<percent>\t<state>" per line.
    function parseHistory(text: string): var {
        const entries = []
        for (const line of String(text || "").split("\n")) {
            const fields = line.trim().split(/\s+/)
            if (fields.length < 2)
                continue
            const t = Number(fields[0]), p = Number(fields[1])
            if (!Number.isFinite(t) || !Number.isFinite(p) || t <= 0 || p < 0 || p > 100)
                continue
            entries.push({ t: t, p: p / 100, charging: fields[2] === "charging" })
        }
        entries.sort((a, b) => a.t - b.t)
        return entries
    }

    // Level at the end of each bucket, carrying the last known reading
    // forward. Buckets before the first reading are left out, so a short
    // history starts part-way across the graph instead of inventing data.
    function resampleHistory(entries: var, now: real, window: real, buckets: int): var {
        const values = []
        const step = window / buckets
        let index = -1
        for (let bucket = 0; bucket < buckets; bucket++) {
            const end = now - window + (bucket + 1) * step
            while (index + 1 < entries.length && entries[index + 1].t <= end)
                index++
            if (index >= 0)
                values.push(entries[index].p)
        }
        return values
    }

    function mergeHistory(fromFile: var): void {
        const now = Date.now() / 1000
        const oldest = now - historyWindow - 3600
        const lastFileTime = fromFile.length ? fromFile[fromFile.length - 1].t : 0
        // Live samples are newer than UPower's last save; keep those only.
        const live = chargeLog.filter(entry => entry.live && entry.t > lastFileTime)
        chargeLog = fromFile.filter(entry => entry.t >= oldest).concat(live)
        history = resampleHistory(chargeLog, now, historyWindow, historyBuckets)
    }

    function noteSample(): void {
        if (!available)
            return
        const now = Date.now() / 1000
        const log = chargeLog.filter(entry => entry.t >= now - historyWindow - 3600)
        log.push({ t: now, p: percentage, charging: charging, live: true })
        chargeLog = log
        history = resampleHistory(chargeLog, now, historyWindow, historyBuckets)
    }

    property Timer historySampler: Timer {
        interval: 60000
        repeat: true
        running: root.historyWanted && root.available
        onTriggered: root.noteSample()
    }

    property Process historyQuery: Process {
        command: ["sh", "-c", "f=$(ls -t /var/lib/upower/history-charge-*.dat 2>/dev/null | head -n 1); "
            + "[ -n \"$f\" ] && tail -n 800 \"$f\"; exit 0"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.mergeHistory(root.parseHistory(text))
        }
    }

    function formatDuration(seconds): string {
        if (!Number.isFinite(seconds) || seconds <= 0 || seconds > 172800)
            return ""
        const minutes = Math.round(seconds / 60)
        const hours = Math.floor(minutes / 60)
        const remainder = minutes % 60
        return hours > 0 ? hours + "h " + remainder + "m" : minutes + "m"
    }

    function syncPowerState(): void {
        if (!available) {
            powerStateInitialized = false
            return
        }
        if (!eventsEnabled || !powerStateInitialized) {
            previousOnBattery = onBattery
            powerStateInitialized = true
            return
        }
        if (previousOnBattery === onBattery)
            return
        previousOnBattery = onBattery
        console.info("Minimal power source:", onBattery
            ? "battery" : "external power")
        if (Config.idle.powerSoundsEnabled) {
            Quickshell.execDetached([Quickshell.shellDir
                + "/scripts/power-sound.sh",
                onBattery ? "disconnected" : "connected"])
        }
        if (onBattery)
            powerDisconnected()
        else
            powerConnected()
    }

    onOnBatteryChanged: syncPowerState()
    onAvailableChanged: syncPowerState()

    // Track the battery device directly. On some Zephyrus firmware the
    // aggregate UPower.onBattery flag is held false by a stale UCSI source,
    // while the battery's state still changes correctly for both barrel AC
    // and USB-C Power Delivery.
    property Connections batteryStateEvents: Connections {
        target: root.device
        function onStateChanged(): void {
            Qt.callLater(root.syncPowerState)
        }
        function onReadyChanged(): void {
            Qt.callLater(root.syncPowerState)
        }
    }

    property Connections aggregatePowerEvents: Connections {
        target: UPower
        function onOnBatteryChanged(): void {
            Qt.callLater(root.syncPowerState)
        }
    }

    property Timer startupGuard: Timer {
        interval: 900
        running: true
        onTriggered: {
            root.eventsEnabled = true
            root.syncPowerState()
        }
    }
}
