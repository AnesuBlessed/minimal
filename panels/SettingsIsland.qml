import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2

    SettingsPage.SettingsGroup {
        SettingsPage.SettingsLinkRow {
            divider: false
            title: "Size"
            detail: "Resting "
                + Math.round((Config.island.dormantWidth - 150) / 170 * 100) + "% · hover "
                + Math.round((Config.island.hoverWidth - 470) / 290 * 100) + "% · expanded "
                + Math.round((Config.island.expandedWidth - 620) / 280 * 100) + "%"
            actionText: "Live edit"
            onActivated: {
                page.pillPreviewMode = "rest"
                page.islandEditor = "geometry"
            }
        }
        SettingsPage.SettingsLinkRow {
            title: "Content"
            detail: "Resting slot, hover items, and sizes"
            actionText: "Customize"
            onActivated: {
                page.pillPreviewMode = "rest"
                page.islandEditor = "content"
            }
        }
        SettingsPage.SettingsLinkRow {
            title: "Placement"
            detail: "Gap and workspace clearance"
            actionText: "Edit"
            onActivated: page.islandEditor = "placement"
        }
    }

    SettingsPage.SettingsGroup {
        SettingsPage.ChoiceRow {
            divider: false
            title: "Style"
            detail: Config.appearance.islandAttached
                ? "Connected to the top edge"
                : "Detached, using the top gap"
            options: [{ id: "floating", label: "Floating" }, { id: "attached", label: "Attached" }]
            current: Config.appearance.islandStyle
            onChosen: id => AppearanceService.setIslandStyle(id)
        }
        SettingsPage.ChoiceRow {
            title: "Clock"
            detail: "Resting, hover, and clock views"
            options: [{ id: "12", label: "12 hour" }, { id: "24", label: "24 hour" }]
            current: Config.appearance.use24HourClock ? "24" : "12"
            onChosen: id => SettingsStore.setClock24Hour(id === "24")
        }
        SettingsPage.ToggleRow {
            title: "Reduce motion"
            detail: "Fewer morphs and fades"
            checked: Config.appearance.reducedMotion
            onToggled: enabled => AppearanceService.setReducedMotion(enabled)
        }
    }

    SettingsPage.SettingsAdvanced {
        open: page.advancedOpen
        onToggled: page.advancedOpen = !page.advancedOpen
        summary: "Border, auto hide, density, corners, animation"
        ColumnLayout {
            spacing: Theme.space2
            SettingsPage.SettingsGroup {
                SettingsPage.ToggleRow {
                    divider: false
                    title: "Border"
                    detail: Config.island.borderEnabled
                        ? "Uses the active theme outline"
                        : "Hidden · thickness is kept"
                    checked: Config.island.borderEnabled
                    onToggled: enabled => AppearanceService.setIslandBorderEnabled(enabled)
                }
                SettingsPage.SliderRow {
                    visible: Config.island.borderEnabled
                    title: "Border thickness"
                    from: 1; to: 4
                    suffix: " px"
                    value: Config.island.borderThickness
                    onAdjusted: value => AppearanceService.setIslandMetric("borderThickness", value)
                }
            }
            SettingsPage.SettingsGroup {
                SettingsPage.ToggleRow {
                    divider: false
                    title: "Auto hide"
                    detail: Config.island.autoHide
                        ? (Config.island.showRevealLip
                            ? "Leaves a four-pixel reveal edge at the top"
                            : "Invisible until you reach the top edge")
                        : "The resting Island stays visible"
                    checked: Config.island.autoHide
                    onToggled: enabled => SettingsStore.setIslandAutoHide(enabled)
                }
                SettingsPage.ToggleRow {
                    visible: Config.island.autoHide
                    title: "Reveal lip"
                    checked: Config.island.showRevealLip
                    onToggled: enabled => SettingsStore.setIslandRevealLip(enabled)
                }
                SettingsPage.StepRow {
                    visible: Config.island.autoHide
                    title: "Hide after"
                    value: Config.island.autoHideDelay / 1000
                    from: 1; to: 10; suffix: "sec"
                    onAdjusted: value => SettingsStore.setIslandMetric("autoHideDelay", value * 1000)
                }
            }
            SettingsPage.SettingsGroup {
                SettingsPage.ChoiceRow {
                    divider: false
                    title: "Density"
                    detail: "Spacing between items"
                    options: [
                        { id: "compact", label: "Compact" },
                        { id: "balanced", label: "Balanced" },
                        { id: "airy", label: "Airy" }
                    ]
                    current: Config.appearance.density
                    onChosen: id => AppearanceService.setDensity(id)
                }
                SettingsPage.ChoiceRow {
                    title: "Corners"
                    detail: "Card and picker corners"
                    options: [
                        { id: "subtle", label: "Subtle" },
                        { id: "balanced", label: "Balanced" },
                        { id: "round", label: "Round" }
                    ]
                    current: Config.appearance.cornerStyle
                    onChosen: id => AppearanceService.setCornerStyle(id)
                }
                SettingsPage.ChoiceRow {
                    title: "Animation"
                    detail: Config.appearance.reducedMotion
                        ? "Off while Reduce motion is on"
                        : "Morph and feedback timing"
                    options: [
                        { id: "quick", label: "Quick" },
                        { id: "balanced", label: "Balanced" },
                        { id: "calm", label: "Calm" }
                    ]
                    current: Config.appearance.motionSpeed
                    choicesAvailable: !Config.appearance.reducedMotion
                    onChosen: id => AppearanceService.setMotionSpeed(id)
                }
            }
            SettingsPage.ResetRow { onReset: AppearanceService.resetIslandAndMotion() }
        }
    }
}
