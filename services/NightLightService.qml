pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

// Night light: hyprsunset warms the screen while it runs, and Hyprland puts
// the normal colours back the moment it stops. "auto" runs it from sunset
// to sunrise at the weather location (19:00 to 07:00 without one).
// Started once from shell.qml; ends with the shell, which also ends the tint.
QtObject {
    id: root

    readonly property string mode: Config.nightLight.mode
    readonly property int temperature: Config.nightLight.temperature
    readonly property int defaultStart: 19 * 60
    readonly property int defaultEnd: 7 * 60
    readonly property int startMinute: minutesOf(WeatherService.sunset, defaultStart)
    readonly property int endMinute: minutesOf(WeatherService.sunrise, defaultEnd)
    readonly property bool scheduledNight: isNight(ShellState.now, startMinute, endMinute)
    readonly property bool wanted: mode === "on" || (mode === "auto" && scheduledNight)
    property bool started: false
    // False once hyprsunset failed to start several times (not installed).
    property bool available: true
    property int failures: 0
    property bool restartPending: false
    readonly property bool active: started && available && wanted

    readonly property string detailLabel: !available ? "Unavailable"
        : mode === "auto" ? (wanted ? "Auto · until " + clockLabel(endMinute)
            : "Auto · from " + clockLabel(startMinute))
        : mode === "on" ? "On" : "Off"

    function start(): void {
        started = true
        sync()
    }

    // "HH:mm" to minutes since midnight; anything else gives the fallback.
    function minutesOf(clock, fallback: int): int {
        const match = /^(\d{1,2}):(\d{2})$/.exec(String(clock || "").trim())
        if (!match)
            return fallback
        const hours = Number(match[1])
        const minutes = Number(match[2])
        return hours < 24 && minutes < 60 ? hours * 60 + minutes : fallback
    }

    function clockLabel(minute: int): string {
        const hours = Math.floor(minute / 60)
        const minutes = minute % 60
        return (hours < 10 ? "0" : "") + hours + ":" + (minutes < 10 ? "0" : "") + minutes
    }

    // The night window usually crosses midnight (19:00 to 07:00).
    function isNight(now, start: int, end: int): bool {
        const minute = now.getHours() * 60 + now.getMinutes()
        if (start === end)
            return false
        return start > end ? minute >= start || minute < end
            : minute >= start && minute < end
    }

    // The Control Center chip: Off -> On -> Auto -> Off.
    function cycleMode(): void {
        setMode(mode === "off" ? "on" : mode === "on" ? "auto" : "off")
    }

    function setMode(next: string): bool {
        available = true
        failures = 0
        return SettingsStore.setNightLightMode(next)
    }

    function setTemperature(kelvin: real): bool {
        return SettingsStore.setNightLightTemperature(kelvin)
    }

    function sync(): void {
        if (active && !sunsetProcess.running && !restartPending) {
            sunsetProcess.command = ["hyprsunset", "-t", String(temperature)]
            sunsetProcess.running = true
        } else if (!active && sunsetProcess.running) {
            sunsetProcess.running = false
        }
    }

    onActiveChanged: sync()
    // A new temperature needs a new hyprsunset.
    onTemperatureChanged: {
        if (!sunsetProcess.running)
            return
        restartPending = true
        sunsetProcess.running = false
    }

    property Process sunsetProcess: Process {
        property real startedAt: 0
        onRunningChanged: {
            if (running) {
                startedAt = Date.now()
                return
            }
            if (root.restartPending) {
                root.restartPending = false
                root.sync()
                return
            }
            // Stopped on its own while still wanted: retry a few times, then
            // give up (hyprsunset missing or refused by the compositor).
            if (!root.active)
                return
            if (Date.now() - startedAt > 30000)
                root.failures = 0
            root.failures += 1
            if (root.failures >= 3)
                root.available = false
            else
                root.retry.restart()
        }
    }

    property Timer retry: Timer {
        interval: 5000
        onTriggered: root.sync()
    }
}
