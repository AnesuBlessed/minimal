import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

ColumnLayout {
    id: root

    property bool pageVisible: false
    property bool advancedOpen: false
    readonly property alias controller: displayControl
    signal advancedToggled()

    spacing: Theme.space2

    // The active bindings can fire before Component.onCompleted, even on
    // different event-loop turns. Each helper waits for its initial values
    // before issuing the first query, then follows subsequent activations.
    DisplayOverview {
        id: displayOverview
        Layout.fillWidth: true
        active: root.visible
        previewing: displayControl.previewing
        controllerBusy: displayControl.inFlight
        onPlacementRequested: (name, anchor, side, alignment) =>
            displayControl.run("preview-place", [name, anchor, side, alignment])
    }

    DisplaySpecialControl {
        id: specialDisplays
        Layout.fillWidth: true
        active: root.visible
        display: displayOverview.selected
        displays: displayOverview.displays
        previewing: displayControl.previewing
        controllerBusy: displayControl.inFlight
        onPreviewRequested: (action, args) => displayControl.run(action, args)
    }

    DisplayScaleControl {
        id: displayControl
        Layout.fillWidth: true
        active: root.visible || (root.pageVisible && previewing)
        display: displayOverview.selected
        displays: displayOverview.displays
        snapshotValid: displayOverview.errorMessage.length === 0
        showAdvanced: root.advancedOpen
        onDisplayRefreshRequested: { displayOverview.refresh(); specialDisplays.refresh() }
    }

    SettingsPage.GroupLabel { text: "Night light" }
    SettingsPage.SettingsGroup {
        SettingsPage.ChoiceRow {
            divider: false
            title: "Night light"
            detail: !NightLightService.available
                ? "hyprsunset is missing; run minimal-update"
                : NightLightService.mode === "auto"
                    ? "Warmer colours from " + NightLightService.clockLabel(NightLightService.startMinute)
                        + " to " + NightLightService.clockLabel(NightLightService.endMinute)
                    : "Warmer colours that are easier on the eyes at night"
            options: [{ id: "off", label: "Off" }, { id: "on", label: "On" },
                { id: "auto", label: "Sunset" }]
            current: NightLightService.mode
            onChosen: id => NightLightService.setMode(id)
        }
        SettingsPage.StepRow {
            title: "Warmth"
            detail: "Lower is warmer"
            value: Config.nightLight.temperature
            from: 2500; to: 5500; stepSize: 100; suffix: "K"
            onAdjusted: value => NightLightService.setTemperature(value)
        }
    }

    SettingsPage.SettingsGroup {
        visible: HyprlandService.connectedMonitors.length > 1
        SettingsPage.ChoiceRow {
            divider: false
            title: "Island placement"
            detail: Config.displays.islandPolicy === "focused"
                ? "Follows the display you are using"
                : HyprlandService.connectedMonitors.length + " displays · top center"
            options: [{ id: "all", label: "All displays" },
                { id: "focused", label: "Display in use" },
                { id: "primary", label: "Primary only" }]
            current: Config.displays.islandPolicy
            onChosen: id => HyprlandService.setIslandPolicy(id)
        }
    }

    SettingsPage.SettingsAdvanced {
        open: root.advancedOpen
        onToggled: root.advancedToggled()
        summary: "Exact position, automatic restore, saved layouts"

        ColumnLayout {
            spacing: Theme.space2

            DisplayAutoControl {
                Layout.fillWidth: true
                active: root.visible && root.advancedOpen
                busy: displayControl.previewing || displayControl.inFlight
            }

            DisplayProfileControl {
                Layout.fillWidth: true
                active: root.visible && root.advancedOpen
                display: displayOverview.selected
                snapshotValid: displayOverview.errorMessage.length === 0
                previewing: displayControl.previewing
                controllerBusy: displayControl.inFlight
                onPreviewRequested: name => displayControl.run("preview-profile", [name])
            }

            SettingsPage.ResetRow { onReset: HyprlandService.resetDisplayPreferences() }
        }
    }
}
