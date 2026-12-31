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
            title: "Do not disturb"
            detail: "Silence alerts, keep history"
            checked: NotificationService.doNotDisturb
            onToggled: enabled => NotificationService.setDoNotDisturb(enabled)
        }
        SettingsPage.ToggleRow {
            title: "Notification banners"
            detail: "Standard notifications appear in the Island"
            checked: Config.notifications.showPopups
            onToggled: enabled => NotificationService.setShowPopups(enabled)
        }
        SettingsPage.ToggleRow {
            title: "Allow critical alerts"
            checked: Config.notifications.allowCriticalAlerts
            onToggled: enabled => NotificationService.setAllowCriticalAlerts(enabled)
        }
    }

    SettingsPage.SettingsAdvanced {
        open: page.advancedOpen
        onToggled: page.advancedOpen = !page.advancedOpen
        summary: "Banner timing, history size"
        ColumnLayout {
            spacing: Theme.space2
            SettingsPage.SettingsGroup {
                SettingsPage.StepRow {
                    divider: false
                    title: "Standard banner time"
                    value: Config.notifications.timeout / 1000
                    from: 2; to: 10; suffix: "sec"
                    onAdjusted: value => NotificationService.setDuration("timeout", value * 1000)
                }
                SettingsPage.StepRow {
                    title: "Critical banner time"
                    value: Config.notifications.criticalTimeout / 1000
                    from: 4; to: 15; suffix: "sec"
                    onAdjusted: value => NotificationService.setDuration("criticalTimeout", value * 1000)
                }
                SettingsPage.StepRow {
                    title: "History size"
                    detail: "Recent items, stored locally"
                    value: Config.notifications.historyLimit
                    from: 20; to: 100
                    onAdjusted: value => NotificationService.setHistoryLimit(value)
                }
            }
            SettingsPage.ResetRow { onReset: NotificationService.resetPreferences() }
        }
    }
}
