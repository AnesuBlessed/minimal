pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

// Minimal's event sounds: a small generated instrument set (assets/sounds, made by
// tools/render-sounds.py), each allowed by its own switch in Settings →
// Sounds under one master switch and level. They play through the default
// output like any other sound, so a muted output silences them.
//
// The shell plays: notifications (silent in Do not disturb; critical ones
// always), recording start and stop, a failed capture, the charger,
// battery warnings (even in Do not disturb), the volume keys (one tick
// once the level settles, at the new level), USB and Bluetooth devices,
// and the login chime. scripts/sound.sh plays the screenshot shutter
// (capturectl.sh) and the lock and unlock sounds (lock.sh), which happen
// outside the shell.
//
// Started once from shell.qml.
Singleton {
    id: root

    readonly property string helperPath: Quickshell.shellDir + "/scripts/sound.sh"
    // Event -> the Config.sounds switch that allows it (as in sound.sh).
    readonly property var switches: ({
        "notification": "notifications",
        "critical": "critical",
        "shutter": "capture",
        "record-start": "capture",
        "record-stop": "capture",
        "charger-in": "charger",
        "charger-out": "charger",
        "battery-low": "battery",
        "battery-critical": "battery",
        "volume": "volumeKeys",
        "lock": "lock",
        "unlock": "lock",
        "login": "login",
        "device-in": "devices",
        "device-out": "devices",
        "error": "errors"
    })

    property bool started: false
    // No volume ticks or device sounds while the session settles: the
    // output, its level and the devices all appear in the first seconds.
    property bool settled: false
    property var lastPlayed: ({})
    property var volumeSink: null
    property int usbAdded: 0
    property int usbRemoved: 0

    function start(): void {
        if (started)
            return
        started = true
        settle.start()
        if (allowed("login"))
            Quickshell.execDetached([helperPath, "--login", String(Config.sounds.volume)])
    }

    function allowed(event: string): bool {
        const key = switches[event]
        return !!key && Config.sounds.enabled && Config.sounds[key] === true
    }

    // Plays `event` when its switch allows it. The same event at most once
    // in 150 ms, so a burst (several notifications at once) is one sound.
    function play(event: string): void {
        if (!started || !allowed(event))
            return
        const now = Date.now()
        if (now - (lastPlayed[event] || 0) < 150)
            return
        const next = Object.assign({}, lastPlayed)
        next[event] = now
        lastPlayed = next
        Quickshell.execDetached([helperPath, "--play", event,
            String(Config.sounds.volume)])
    }

    // Settings → Sounds: hear an event as it is switched on, or the level
    // as it is set. Only when allowed, so a switched-off event stays silent.
    function preview(event: string): void {
        Qt.callLater(() => root.play(event))
    }

    // A new notification: critical ones always sound; others stay silent in
    // Do not disturb or when the sender asks (`suppress-sound`, which
    // Minimal's own notifications use when they have a sound of their own).
    function notificationArrived(critical: bool, hints): void {
        if (hints && hints["suppress-sound"] === true)
            return
        if (critical)
            play("critical")
        else if (!Config.notifications.doNotDisturb)
            play("notification")
    }

    property Timer settle: Timer {
        interval: 4000
        onTriggered: {
            root.volumeSink = AudioService.sink
            root.settled = true
        }
    }

    // One tick once the level stops changing: holding a volume key (or
    // dragging a slider) gives one sound at the new level, not a rattle.
    // Switching outputs changes the level too, but not by the user's hand.
    property Connections audioEvents: Connections {
        target: AudioService

        function onVolumeChanged(): void {
            if (!root.settled || !AudioService.available)
                return
            if (AudioService.sink !== root.volumeSink) {
                root.volumeSink = AudioService.sink
                return
            }
            root.volumeTick.restart()
        }
    }

    property Timer volumeTick: Timer {
        interval: 260
        onTriggered: if (!AudioService.muted) root.play("volume")
    }

    property Connections batteryEvents: Connections {
        target: BatteryService

        function onPowerConnected(): void { root.play("charger-in") }
        function onPowerDisconnected(): void { root.play("charger-out") }
    }

    property Connections bluetoothEvents: Connections {
        target: BluetoothService

        function onDeviceArrived(): void { if (root.settled) root.play("device-in") }
        function onDeviceLeft(): void { if (root.settled) root.play("device-out") }
    }

    property Connections captureEvents: Connections {
        target: CaptureService

        // A recording of the system sound would begin with its own start
        // tone, so that one starts silently.
        function onRecordingStarted(): void {
            if (!CaptureService.pendingRecordingAudio)
                root.play("record-start")
        }
        function onRecordingFinished(success: bool): void {
            root.play(success ? "record-stop" : "error")
        }
    }

    // USB devices: one event per device (not per interface). A burst is
    // gathered first; adds and removes together are a re-enumeration (a
    // resume, a dock waking up), not something you plugged in, and stay
    // silent. Runs only while device sounds are on.
    property Process usbMonitor: Process {
        running: root.settled && Config.sounds.enabled && Config.sounds.devices
        command: ["udevadm", "monitor", "--udev", "--subsystem-match=usb/usb_device"]
        stdout: SplitParser {
            onRead: line => {
                const match = /^UDEV\s+\[[^\]]*\]\s+(add|remove)\s/.exec(line)
                if (!match)
                    return
                if (match[1] === "add")
                    root.usbAdded += 1
                else
                    root.usbRemoved += 1
                root.usbBurst.restart()
            }
        }
    }

    property Timer usbBurst: Timer {
        interval: 450
        onTriggered: {
            if (root.usbAdded > 0 && root.usbRemoved === 0)
                root.play("device-in")
            else if (root.usbRemoved > 0 && root.usbAdded === 0)
                root.play("device-out")
            root.usbAdded = 0
            root.usbRemoved = 0
        }
    }
}
