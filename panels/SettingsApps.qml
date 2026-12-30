import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2
    Component.onCompleted: AppLifecycleService.refresh()

    SettingsPage.SettingsGroup {
        SettingsPage.ToggleRow {
            divider: false
            title: "Close unused background apps"
            detail: "Close apps and helpers after " + Config.apps.graceMinutes
                + (Config.apps.graceMinutes === 1 ? " minute" : " minutes")
                + " idle without a window. "
                + "Audio and heavy disk activity delay cleanup."
            checked: Config.apps.closeUnused
            onToggled: enabled => {
                SettingsStore.setCloseUnusedApps(enabled)
                if (enabled)
                    AppLifecycleService.refresh()
            }
        }
        SettingsPage.StepRow {
            title: "Wait before closing"
            detail: "Checks once a minute after the app has started"
            value: Config.apps.graceMinutes
            from: 1; to: 120; suffix: "min"
            onAdjusted: value =>
                SettingsStore.setAppGraceMinutes(value)
        }
    }

    SettingsPage.GroupLabel { text: "Resident now" }
    SettingsPage.SettingsGroup {
        SettingsPage.SettingsRow {
            divider: false
            title: AppLifecycleService.statusLabel
            detail: AppLifecycleService.actionMessage.length > 0
                ? AppLifecycleService.actionMessage
                : "Only apps with no open window are listed"
            detailColor: AppLifecycleService.actionMessage.length > 0
                ? Theme.success : Theme.surfaceVariantText
            SettingsChoice {
                compact: true
                readonly property bool canClean: AppLifecycleService.enabled
                    && !AppLifecycleService.reason.length
                    && AppLifecycleService.eligibleCount > 0
                label: canClean ? "Clean idle (" + AppLifecycleService.eligibleCount + ")" : "Rescan"
                available: !AppLifecycleService.busy
                onActivated: AppLifecycleService.scan(canClean)
            }
        }
        Repeater {
            model: AppLifecycleService.residentApps
            delegate: SettingsPage.SettingsRow {
                required property var modelData
                title: modelData.name
                detail: modelData.rssMb + " MB · "
                    + (modelData.activity || ("Idle for "
                        + page.residentAgeLabel(modelData.residentSeconds)))
                TextButton {
                    compact: true
                    text: "Close"
                    accessibleName: "Close " + modelData.name
                    busy: AppLifecycleService.busy
                    onClicked: AppLifecycleService.terminate(
                        modelData.group)
                }
            }
        }
    }

    SettingsPage.InfoStrip {
        visible: AppLifecycleService.errorMessage.length > 0
            || !AppLifecycleService.windowsAvailable
        Layout.fillWidth: true
        error: AppLifecycleService.errorMessage.length > 0
        glyph: Icons.info
        message: AppLifecycleService.errorMessage.length > 0
            ? AppLifecycleService.errorMessage
            : AppLifecycleService.reason
    }
}
