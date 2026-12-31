import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2
    Component.onCompleted: {
        PowerProfileService.refreshStatus()
        BatteryCareService.refreshStatus(false)
    }

    SettingsPage.SettingsGroup {
        SettingsPage.ToggleRow {
            divider: false
            title: "Keep awake"
            detail: "Pause every idle stage"
            checked: IdleService.inhibited
            onToggled: enabled => {
                if (enabled !== IdleService.inhibited)
                    IdleService.toggleInhibition()
            }
        }
    }

    SettingsPage.GroupLabel { text: "Power" }
    SettingsPage.SettingsGroup {
        SettingsPage.ChoiceRow {
            divider: false
            title: "Power mode"
            detail: PowerProfileService.hint.length > 0 ? PowerProfileService.hint
                : PowerProfileService.backend.length > 0
                    ? "Served by " + PowerProfileService.backend
                    : "How hard the processor works"
            options: PowerProfileService.options.map(option =>
                ({ id: option.id, label: option.name, available: option.available }))
            current: PowerProfileService.available ? PowerProfileService.profileId : ""
            choicesAvailable: PowerProfileService.available
            onChosen: id => PowerProfileService.setProfileId(id)
        }
        SettingsPage.ToggleRow {
            visible: PowerProfileService.available
            title: "Power saver effects"
            detail: "Dims the screen to " + Config.idle.saverBrightness
                + "% and pauses window animations; other modes undo it"
            checked: Config.idle.saverEffects
            onToggled: enabled => SettingsStore.setSaverEffects(enabled)
        }
        SettingsPage.ChoiceRow {
            visible: BatteryService.available
            title: "Charge limit"
            detail: BatteryCareService.summary
            detailColor: BatteryCareService.error.length > 0
                ? Theme.error : Theme.surfaceVariantText
            options: BatteryCareService.options
            current: BatteryCareService.busy && BatteryCareService.pendingLimit.length > 0
                && BatteryCareService.pendingLimit !== "full"
                ? BatteryCareService.pendingLimit : BatteryCareService.limit
            choicesAvailable: BatteryCareService.supported && !BatteryCareService.busy
            onChosen: id => BatteryCareService.setLimit(id)
        }
        SettingsPage.SettingsLinkRow {
            visible: BatteryService.available && BatteryCareService.limitActive
            title: "Charge to 100% once"
            detail: BatteryService.onBattery ? "Connect the charger first"
                : "For a long day away from power; the limit returns when you unplug"
            actionText: "Charge"
            available: !BatteryService.onBattery && !BatteryCareService.busy
            onActivated: BatteryCareService.fullChargeOnce()
        }
    }

    SettingsPage.GroupLabel { text: "Idle sequence" }
    SettingsPage.SettingsGroup {
        SettingsPage.ToggleRow {
            divider: false
            title: "Manage Hypridle timing"
            detail: IdleService.statusLabel
            checked: Config.idle.managed
            onToggled: enabled => IdleService.setManaged(enabled)
        }
        SettingsPage.StepRow {
            title: "Dim screen after"
            value: Config.idle.dimMinutes
            from: 1; to: 999; suffix: "min"
            onAdjusted: value => IdleService.setMetric("dimMinutes", value)
        }
        SettingsPage.StepRow {
            title: "Lock after"
            value: Config.idle.lockMinutes
            from: 1; to: 999; suffix: "min"
            onAdjusted: value => IdleService.setMetric("lockMinutes", value)
        }
        SettingsPage.StepRow {
            title: "Display off after"
            value: Config.idle.displayOffMinutes
            from: 1; to: 999; suffix: "min"
            onAdjusted: value => IdleService.setMetric("displayOffMinutes", value)
        }
        SettingsPage.StepRow {
            title: "Suspend after"
            value: Config.idle.suspendMinutes
            from: 1; to: 999; suffix: "min"
            onAdjusted: value => IdleService.setMetric("suspendMinutes", value)
        }
    }

    SettingsPage.SettingsAdvanced {
        open: page.advancedOpen
        onToggled: page.advancedOpen = !page.advancedOpen
        summary: "Hibernate, dim level"
        ColumnLayout {
            spacing: Theme.space2
            SettingsPage.SettingsGroup {
                SettingsPage.StepRow {
                    divider: false
                    title: "Hibernate after"
                    value: Config.idle.hibernateMinutes
                    from: 1; to: 999; suffix: "min"
                    onAdjusted: value => IdleService.setMetric("hibernateMinutes", value)
                }
                SettingsPage.StepRow {
                    title: "Dim brightness"
                    detail: "Screen level while dimmed"
                    value: Config.idle.dimPercent
                    from: 5; to: 90; suffix: "%"
                    onAdjusted: value => IdleService.setMetric("dimPercent", value)
                }
            }
            SettingsPage.ResetRow { onReset: IdleService.resetPolicy() }
        }
    }
}
