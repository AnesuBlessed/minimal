import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2

    SettingsPage.SettingsGroup {
        SettingsPage.ToggleRow {
            divider: false
            title: "Event sounds"
            detail: Config.sounds.enabled
                ? "Soft tones for the events below"
                : "Off · everything stays silent"
            checked: Config.sounds.enabled
            onToggled: enabled => {
                SettingsStore.setSoundToggle("enabled", enabled)
                if (enabled)
                    SoundService.preview("notification")
            }
        }
        SettingsPage.SliderRow {
            title: "Sound level"
            detail: "On top of the output volume; muting the output silences them"
            from: 0.1
            to: 1
            stepSize: 0.05
            displayScale: 100
            suffix: "%"
            applyOnRelease: true
            available: Config.sounds.enabled
            value: Config.sounds.volume
            onAdjusted: value => {
                SettingsStore.setSoundVolume(value)
                SoundService.preview("notification")
            }
        }
    }

    SettingsPage.SettingsGroup {
        Repeater {
            model: [
                { key: "notifications", sample: "notification", title: "Notifications", detail: "A light tick; silent in Do not disturb" },
                { key: "critical", sample: "critical", title: "Critical alerts", detail: "A distinct tone that always plays" },
                { key: "capture", sample: "shutter", title: "Screenshots and recording", detail: "Shutter, recording start and stop" },
                { key: "charger", sample: "charger-in", title: "Charger", detail: "Plugged in and unplugged" },
                { key: "battery", sample: "battery-low", title: "Battery warnings", detail: "Low and very low, even in Do not disturb" },
                { key: "volumeKeys", sample: "volume", title: "Volume changes", detail: "One tick at the new level" },
                { key: "lock", sample: "unlock", title: "Lock and unlock", detail: "A soft close and open" },
                { key: "login", sample: "login", title: "Login", detail: "A short chime when the session starts" },
                { key: "devices", sample: "device-in", title: "Devices", detail: "USB and Bluetooth connected or removed" },
                { key: "errors", sample: "error", title: "Failures", detail: "A low tone when a capture fails" }
            ]
            delegate: SettingsPage.ToggleRow {
                required property var modelData
                required property int index
                divider: index > 0
                available: Config.sounds.enabled
                title: modelData.title
                detail: modelData.detail
                checked: Config.sounds[modelData.key] === true
                onToggled: enabled => {
                    SettingsStore.setSoundToggle(modelData.key, enabled)
                    if (enabled)
                        SoundService.preview(modelData.sample)
                }
            }
        }
    }

    SettingsPage.ResetRow { onReset: SettingsStore.resetSounds() }
}
