pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import QtCore
import "../core"
import "BatteryHealth.js" as BatteryHealth

QtObject {
    id: root

    readonly property var batteries: UPower.devices.values.filter(device =>
        device?.ready && device.isLaptopBattery && device.isPresent)
    readonly property var device: batteries[0] || null

    readonly property bool available: batteries.length > 0
    // A UPS that UPower knows about (desktops; shown on the Power page).
    readonly property var ups: UPower.devices.values.find(device =>
        device?.ready && device.type === UPowerDeviceType.Ups && device.isPresent) || null
    readonly property string upsStateLabel: !ups ? ""
        : ups.state === UPowerDeviceState.Discharging ? "On battery"
        : ups.state === UPowerDeviceState.Charging ? "Charging"
        : ups.state === UPowerDeviceState.FullyCharged ? "Full" : ""
    // Held at the charge limit (BatteryCareService): plugged in, near the
    // limit and not charging. Firmware reports that as "not charging"
    // (UPower: pending charge), which otherwise counts as charging.
    readonly property bool heldAtLimit: available && BatteryCareService.limitActive
        && !UPower.onBattery
        && percentageInt >= (BatteryCareService.limitPercent > 0
            ? BatteryCareService.limitPercent - 3 : 55)
        && !batteries.some(device => device.state === UPowerDeviceState.Charging)
    readonly property bool charging: available && batteries.some(device =>
        device.state === UPowerDeviceState.Charging
            || (device.state === UPowerDeviceState.PendingCharge && !heldAtLimit))
    // Some firmware keeps reporting a full battery as discharging on AC, with
    // no energy flowing. Against UPower's AC verdict, only believe a
    // discharge that actually draws power (blur saver, power events).
    readonly property bool discharging: available && batteries.some(device =>
        (device.state === UPowerDeviceState.Discharging
            || device.state === UPowerDeviceState.PendingDischarge)
        && (UPower.onBattery || Math.abs(device.changeRate) > 0.01))
    // Real readings: right after boot UPower can list a battery before its
    // charge is known (0% with no capacity), which is not an empty battery.
    readonly property bool readingValid: available && batteries.some(battery =>
        battery.energyCapacity > 0 || battery.percentage > 0)
    // A discharge the battery itself measures (power draw or a time left),
    // not just a "discharging" flag: some desktop boards report a phantom
    // battery that never changes.
    readonly property bool dischargeMeasured: discharging && batteries.some(battery =>
        Math.abs(battery.changeRate) > 0.01 || battery.timeToEmpty > 0)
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
    readonly property color levelColor: !readingValid ? Theme.surfaceVariantText
        : charging ? Theme.success
        : percentageInt <= 10 ? Theme.error
        : percentageInt <= 25 ? Theme.warning
        : percentageInt <= 50 ? (Theme.dark ? "#8ecaff" : "#165c95")
        : Theme.success

    readonly property bool healthAvailable: available && batteries.some(battery =>
        battery.healthSupported && battery.healthPercentage > 0)
    // The fuel gauge's live figure (full capacity / design capacity). It
    // swings with every re-learn, so it is not what the pages show.
    readonly property real rawHealthPercentage: {
        const healthyBatteries = batteries.filter(battery =>
            battery.healthSupported && battery.healthPercentage > 0)
        if (healthyBatteries.length === 0)
            return 0
        return healthyBatteries.reduce((total, battery) =>
            total + battery.healthPercentage, 0) / healthyBatteries.length
    }
    // What the pages show: a 30-day median of daily averages, kept in
    // ~/.local/state/minimal/battery-health.json (services/BatteryHealth.js).
    property int stableHealth: 0
    readonly property real healthPercentage: stableHealth > 0 ? stableHealth : rawHealthPercentage
    readonly property int healthPercentageInt: Math.round(healthPercentage)
    readonly property string healthLabel: !healthAvailable ? "Unavailable"
        : healthPercentageInt >= 90 ? "Excellent"
        : healthPercentageInt >= 80 ? "Good"
        : healthPercentageInt >= 65 ? "Reduced" : "Service recommended"

    // --- Stable health ------------------------------------------------------
    readonly property string healthKey: device
        ? String(device.model || "battery") + "|" + String(device.nativePath || "") : ""
    property var healthState: ({})
    property bool healthLoaded: false

    function loadHealth(): void {
        if (healthLoaded)
            return
        healthLoaded = true
        let parsed = {}
        try {
            parsed = JSON.parse(healthFile.text() || "{}")
        } catch (error) {
            parsed = {}
        }
        healthState = parsed
        sampleHealth()
    }

    function sampleHealth(): void {
        if (!healthLoaded || !healthAvailable || healthKey === "")
            return
        const now = new Date()
        const recorded = BatteryHealth.record(healthState, healthKey, rawHealthPercentage, now)
        const presented = BatteryHealth.present(recorded, now)
        healthState = presented.state
        stableHealth = Math.round(presented.shown)
        healthFile.setText(JSON.stringify(healthState) + "\n")
    }

    onHealthAvailableChanged: if (healthAvailable) loadHealth()
    onHealthKeyChanged: if (healthLoaded) sampleHealth()
    // A new gauge figure counts once it has held for a minute.
    onRawHealthPercentageChanged: if (healthLoaded) healthSettle.restart()

    property Timer healthSettle: Timer {
        interval: 60000
        onTriggered: root.sampleHealth()
    }
    // One reading every half hour: the day's average is weighted by time,
    // not by how often the gauge happened to change.
    property Timer healthTick: Timer {
        interval: 30 * 60 * 1000
        repeat: true
        running: root.healthAvailable
        onTriggered: root.sampleHealth()
    }
    property FileView healthFile: FileView {
        path: StandardPaths.writableLocation(StandardPaths.GenericStateLocation)
            + "/minimal/battery-health.json"
        watchChanges: false
        blockLoading: true
        blockWrites: false
        atomicWrites: true
        printErrors: false
    }
    Component.onCompleted: if (healthAvailable) loadHealth()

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
        if (heldAtLimit)
            return BatteryCareService.limitPercent > 0
                ? "Held at " + BatteryCareService.limitPercent + "%" : "Held at the charge limit"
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

    // Charge history for the Battery page. upowerd notes a reading whenever
    // the charge changes and keeps them across restarts, but only saves its
    // log every ten minutes; scripts/battery-history.sh asks the daemon for
    // the recent readings and adds the saved log. The page reads it when it
    // opens and again each minute while open; nothing runs while closed.
    // A steady charge (plugged in at 100%) produces no new readings, so the
    // last reading before the window is kept: it draws across the graph
    // instead of leaving it empty.
    readonly property int historyWindow: 3 * 3600
    readonly property int historyBuckets: 72
    property int historyUsers: 0
    readonly property bool historyWanted: historyUsers > 0
    function acquireHistory(): void { historyUsers += 1 }
    function releaseHistory(): void { historyUsers = Math.max(0, historyUsers - 1) }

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
            refreshHistory()
        }
    }

    function refreshHistory(): void {
        if (!historyQuery.running)
            historyQuery.running = true
    }

    // UPower's format: "<unix time>\t<percent>\t<state>" per line. Lines
    // with the state "unknown" are upowerd's start markers (value 0), not
    // readings: plotting them drew a drop to 0% at every boot.
    function parseHistory(text: string): var {
        const entries = []
        for (const line of String(text || "").split("\n")) {
            const fields = line.trim().split(/\s+/)
            if (fields.length < 2)
                continue
            if (fields.length > 2 && fields[2] === "unknown")
                continue
            const t = Number(fields[0]), p = Number(fields[1])
            if (!Number.isFinite(t) || !Number.isFinite(p) || t <= 0 || p < 0 || p > 100)
                continue
            entries.push({ t: t, p: p / 100, charging: fields[2] === "charging" })
        }
        entries.sort((a, b) => a.t - b.t)
        return entries
    }

    // Readings inside the window plus the newest one before it, which says
    // what the level was when the window began.
    function windowEntries(entries: var, oldest: real): var {
        let first = 0
        while (first + 1 < entries.length && entries[first + 1].t <= oldest)
            first++
        return entries.slice(first)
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

    function mergeHistory(fromDaemon: var): void {
        const now = Date.now() / 1000
        const last = fromDaemon.length ? fromDaemon[fromDaemon.length - 1].t : 0
        // Samples taken here that are newer than upowerd's last reading.
        const live = chargeLog.filter(entry => entry.live && entry.t > last)
        chargeLog = windowEntries(fromDaemon.concat(live), now - historyWindow)
        history = resampleHistory(chargeLog, now, historyWindow, historyBuckets)
    }

    function noteSample(): void {
        if (!available)
            return
        const now = Date.now() / 1000
        const log = chargeLog.concat([{ t: now, p: percentage, charging: charging, live: true }])
        chargeLog = windowEntries(log, now - historyWindow)
        history = resampleHistory(chargeLog, now, historyWindow, historyBuckets)
    }

    property Timer historySampler: Timer {
        interval: 60000
        repeat: true
        running: root.historyWanted && root.available
        onTriggered: {
            root.noteSample()
            root.refreshHistory()
        }
    }

    property Process historyQuery: Process {
        command: [Quickshell.shellDir + "/scripts/battery-history.sh",
            root.device?.nativePath || ""]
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
        // SoundService plays the charger sounds on these signals.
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

    // One-shot: flips eventsEnabled on and syncs power state once.
    property Timer startupGuard: Timer {
        interval: 900
        repeat: false
        running: !root.eventsEnabled
        onTriggered: {
            root.eventsEnabled = true
            root.syncPowerState()
        }
    }
}
