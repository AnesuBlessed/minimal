import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2

    SettingsPage.SettingsGroup {
        SettingsPage.ChoiceRow {
            divider: false
            title: "Apply selections to"
            detail: Config.wallpaper.target === "all"
                ? "One selection updates every display"
                : "The display that opened Minimal"
            options: [{ id: "current", label: "This display" }, { id: "all", label: "All displays" }]
            current: Config.wallpaper.target
            onChosen: id => WallpaperService.setTarget(id)
        }
        SettingsPage.SettingsRow {
            title: "Transition"
            detail: Config.appearance.reducedMotion
                ? "Reduce motion applies changes instantly; your choice is saved"
                : WallpaperService.backendDetail
            stacked: true
            GridLayout {
                Layout.fillWidth: true
                columns: 4
                columnSpacing: Theme.space1
                rowSpacing: Theme.space1
                Repeater {
                    model: [
                        { id: "fade", label: "Dissolve" }, { id: "slide", label: "Curtain" },
                        { id: "wipe", label: "Sweep" }, { id: "wave", label: "Ripple" },
                        { id: "expand", label: "Bloom" }, { id: "contract", label: "Iris" },
                        { id: "spotlight", label: "Dawn" }, { id: "random", label: "Varied" }
                    ]
                    delegate: SettingsChoice {
                        required property var modelData
                        Layout.fillWidth: true
                        compact: true
                        label: modelData.label
                        selected: Config.wallpaper.transition === modelData.id
                        onActivated: WallpaperService.setTransition(modelData.id)
                    }
                }
            }
        }
    }

    SettingsPage.SettingsAdvanced {
        open: page.advancedOpen
        onToggled: page.advancedOpen = !page.advancedOpen
        summary: "Duration, login video, library"
        ColumnLayout {
            spacing: Theme.space2
            SettingsPage.SettingsGroup {
                SettingsPage.SliderRow {
                    divider: false
                    title: "Transition duration"
                    from: 0.3; to: 2.5; stepSize: 0.1
                    decimals: 1
                    suffix: " s"
                    value: Config.wallpaper.transitionDuration
                    onAdjusted: value => WallpaperService.setTransitionDuration(value)
                }
                SettingsPage.SettingsRow {
                    title: "Login screen video"
                    detail: LoginVideoService.message.length > 0
                        ? LoginVideoService.message
                        : "Silent H.264 in ~/Videos/Minimal Login · used by SDDM at the next login"
                    detailColor: LoginVideoService.error ? Theme.error : Theme.surfaceVariantText
                    TextButton {
                        compact: true
                        text: LoginVideoService.busy ? "Please wait…" : "Choose video"
                        busy: LoginVideoService.busy
                        onClicked: LoginVideoService.run("choose")
                    }
                    TextButton {
                        compact: true
                        text: "Restore default"
                        enabled: !LoginVideoService.busy
                        onClicked: LoginVideoService.run("reset")
                    }
                }
                SettingsPage.SettingsRow {
                    title: "Library"
                    detail: "~/Pictures/Wallpapers"
                }
            }
            SettingsPage.ResetRow { onReset: WallpaperService.resetPreferences() }
        }
    }
}
