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
            title: "Manage Minimal shortcuts"
            detail: ShortcutService.errorMessage.length > 0
                ? ShortcutService.errorMessage
                : ShortcutService.installed
                    ? ShortcutService.statusLabel + " · reversible"
                    : ShortcutService.statusLabel
            detailColor: ShortcutService.errorMessage.length > 0 ? Theme.error : Theme.surfaceVariantText
            checked: ShortcutService.installed
            toggleAvailable: !ShortcutService.busy
            onToggled: enabled => ShortcutService.setManaged(enabled)
        }
    }

    SettingsPage.GroupLabel {
        visible: ShortcutService.installed
        text: "Minimal actions · turned-off actions still work in the shell"
    }
    SettingsPage.SettingsGroup {
        visible: ShortcutService.installed && ShortcutService.entries.length > 0
        Repeater {
            model: ShortcutService.entries
            delegate: SettingsPage.ToggleRow {
                required property var modelData
                required property int index
                divider: index > 0
                title: modelData.label
                detail: modelData.keys
                checked: ShortcutService.enabled(modelData.id)
                toggleAvailable: !ShortcutService.busy && ShortcutService.installed
                onToggled: enabled => ShortcutService.setEnabled(modelData.id, enabled)
            }
        }
    }

    SettingsPage.ResetRow {
        available: !ShortcutService.busy
        onReset: ShortcutService.resetPreferences()
    }
}
