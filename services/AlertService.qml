pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Warnings that must reach you even while a video plays fullscreen, when the
// Island's resting slot (where the battery level lives) is hidden:
//   - battery: a notice at 10%, a critical one at 5%, and at 3% a one-minute
//     warning before the laptop suspends, so work is kept in memory instead
//     of UPower switching it off hard at 2%;
//   - storage: the system disk is nearly full (updates fail when it fills);
//   - Wi-Fi that needs a sign-in page (campus, hotel, café), with a button
//     that opens it.
// Each warning is shown once and re-arms when the condition clears.
// Started once from shell.qml.
QtObject {
    id: root

    readonly property int lowPercent: 10
    readonly property int criticalPercent: 5
    readonly property int suspendPercent: 3
    readonly property int suspendDelay: 60000
    // Fetched over plain HTTP so the network's sign-in page can intercept it.
    readonly property string portalProbe: "http://neverssl.com"
    readonly property real gib: 1073741824

    property bool started: false
    // Highest battery warning shown in this discharge: 0 none, 1 low,
    // 2 critical, 3 suspending. Plugging in, or charging back to low + 3,
    // starts over.
    property int batteryStage: 0
    // Highest charge seen in this discharge (-1: not discharging). Without a
    // measured power draw, a warning needs the charge to have fallen below
    // it: a phantom battery stuck at a low value never warns.
    property int highestSeen: -1
    // A new warning waits for its reading to hold (batteryConfirm), so a
    // value UPower corrects a moment later (at boot, after resume) is not
    // announced.
    property bool confirming: false
    property bool diskWarned: false
    property bool portalWarned: false

    function start(): void {
        if (started)
            return
        started = true
        evaluateBattery()
        portalSettle.restart()
        diskFirstCheck.start()
    }

    function stageFor(percent: int, onBattery: bool): int {
        if (!onBattery)
            return 0
        if (percent <= suspendPercent)
            return 3
        if (percent <= criticalPercent)
            return 2
        if (percent <= lowPercent)
            return 1
        return 0
    }

    // 10% of the disk, at least 2 GiB and at most 10 GiB (system-care.sh
    // uses the same rule for the self-check).
    function diskThreshold(size: real): real {
        return Math.max(2 * gib, Math.min(10 * gib, size / 10))
    }

    function gibLabel(bytes: real): string {
        const value = bytes / gib
        return (value >= 10 ? Math.round(value) : value.toFixed(1)) + " GiB"
    }

    function notify(app: string, urgency: string, icon: string, title: string,
            body: string): void {
        Quickshell.execDetached(["notify-send", "-a", app, "-u", urgency,
            "-i", icon, title, body])
    }

    // Battery warnings have their own sounds (they play even in Do not
    // disturb), so their cards ask the notification sound to stay quiet.
    function notifyBattery(urgency: string, icon: string, title: string,
            body: string, sound: string): void {
        Quickshell.execDetached(["notify-send", "-a", "Battery", "-u", urgency,
            "-h", "boolean:suppress-sound:true", "-i", icon, title, body])
        SoundService.play(sound)
    }

    function evaluateBattery(): void {
        if (!started || !BatteryService.available)
            return
        const percent = BatteryService.percentageInt
        const onBattery = BatteryService.readingValid && BatteryService.discharging
        if (onBattery)
            highestSeen = Math.max(highestSeen, percent)
        if (!onBattery || percent >= lowPercent + 3) {
            if (suspendCountdown.running && !onBattery)
                notify("Battery", "normal", "battery-good-charging",
                    "Suspend cancelled", "The laptop is charging.")
            suspendCountdown.stop()
            resumeRearm.stop()
            batteryConfirm.stop()
            batteryStage = 0
            if (!onBattery)
                highestSeen = -1
            return
        }
        if (!BatteryService.dischargeMeasured && percent >= highestSeen)
            return
        const stage = stageFor(percent, onBattery)
        if (stage <= batteryStage)
            return
        if (!confirming) {
            if (!batteryConfirm.running)
                batteryConfirm.restart()
            return
        }
        batteryStage = stage
        const left = BatteryService.timeToEmpty > 0
            ? " (about " + BatteryService.formatDuration(BatteryService.timeToEmpty) + ")" : ""
        if (stage === 1) {
            notifyBattery("normal", "battery-low", "Battery low",
                percent + "% left" + left + ". Plug in soon.", "battery-low")
        } else if (stage === 2) {
            notifyBattery("critical", "battery-caution", "Battery very low",
                percent + "% left" + left + ". Save your work and plug in now.",
                "battery-critical")
        } else {
            notifyBattery("critical", "battery-empty", "Battery almost empty",
                percent + "% left. The laptop suspends in one minute to keep your work. Plug in to stay on.",
                "battery-critical")
            suspendCountdown.restart()
        }
    }

    function suspendNow(): void {
        if (!BatteryService.readingValid || !BatteryService.discharging
                || BatteryService.percentageInt > suspendPercent) {
            batteryStage = Math.min(batteryStage, 2)
            return
        }
        // hypridle's before-sleep step pauses media and locks the screen.
        Quickshell.execDetached(["systemctl", "suspend"])
        resumeRearm.restart()
    }

    function evaluateDisk(text: string): void {
        const lines = String(text || "").trim().split("\n")
        const fields = lines[lines.length - 1].trim().split(/\s+/)
        const avail = Number(fields[0])
        const size = Number(fields[1])
        if (!Number.isFinite(avail) || !Number.isFinite(size) || size <= 0)
            return
        const threshold = diskThreshold(size)
        if (avail < threshold) {
            if (diskWarned)
                return
            diskWarned = true
            notify("Storage", "normal", "drive-harddisk", "Disk almost full",
                "Only " + gibLabel(avail) + " left of " + gibLabel(size)
                + ". Updates fail when it fills up; delete old downloads or recordings.")
        } else if (avail > threshold * 1.25) {
            diskWarned = false
        }
    }

    function evaluatePortal(): void {
        if (!started)
            return
        if (!NetworkService.captivePortal) {
            portalWarned = false
            return
        }
        if (portalWarned)
            return
        portalWarned = true
        Quickshell.execDetached(["bash", Quickshell.shellDir + "/scripts/notify-open.sh",
            portalProbe, "Wi-Fi", "network-wireless", "Wi-Fi needs sign-in",
            (NetworkService.ssid || "This network")
                + " asks you to sign in before the internet works.", "Sign in"])
    }

    property Connections batteryWatch: Connections {
        target: BatteryService
        function onPercentageIntChanged(): void { root.evaluateBattery() }
        function onOnBatteryChanged(): void { root.evaluateBattery() }
        function onAvailableChanged(): void { root.evaluateBattery() }
    }

    property Timer batteryConfirm: Timer {
        interval: 20000
        onTriggered: {
            root.confirming = true
            root.evaluateBattery()
            root.confirming = false
        }
    }

    property Timer suspendCountdown: Timer {
        interval: root.suspendDelay
        onTriggered: root.suspendNow()
    }

    // Timers do not run while suspended: four minutes after waking on a
    // still-empty battery, warn and count down again.
    property Timer resumeRearm: Timer {
        interval: 240000
        onTriggered: {
            if (root.batteryStage === 3) {
                root.batteryStage = 2
                root.evaluateBattery()
            }
        }
    }

    property Connections networkWatch: Connections {
        target: NetworkService
        function onCaptivePortalChanged(): void { root.portalSettle.restart() }
    }

    // NetworkManager can report a portal for a moment while it connects.
    property Timer portalSettle: Timer {
        interval: 4000
        onTriggered: root.evaluatePortal()
    }

    property Timer diskFirstCheck: Timer {
        interval: 120000
        onTriggered: {
            root.diskQuery.running = true
            root.diskTimer.start()
        }
    }

    property Timer diskTimer: Timer {
        interval: 900000
        repeat: true
        onTriggered: {
            if (!root.diskQuery.running)
                root.diskQuery.running = true
        }
    }

    property Process diskQuery: Process {
        command: ["df", "-B1", "--output=avail,size", "/"]
        stdout: StdioCollector {
            onStreamFinished: root.evaluateDisk(text)
        }
    }
}
