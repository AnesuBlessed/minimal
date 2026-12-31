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
            title: "Track-change presentation"
            detail: "Show new playback briefly"
            checked: Config.media.enabled
            onToggled: enabled => MediaService.setPresentationsEnabled(enabled)
        }
        SettingsPage.ChoiceRow {
            title: "Hover presence"
            detail: "Artwork in the hover view"
            options: [
                { id: "hidden", label: "Hidden" },
                { id: "playing", label: "Playing" },
                { id: "available", label: "Available" }
            ]
            current: Config.media.hoverMode
            onChosen: id => MediaService.setHoverMode(id)
        }
    }

    SettingsPage.SettingsAdvanced {
        open: page.advancedOpen
        onToggled: page.advancedOpen = !page.advancedOpen
        summary: "Presentation time, player priority"
        ColumnLayout {
            spacing: Theme.space2
            SettingsPage.SettingsGroup {
                SettingsPage.StepRow {
                    divider: false
                    title: "Presentation time"
                    detail: "How long a track change stays visible"
                    value: Config.media.presentationTimeout / 1000
                    from: 2; to: 10; suffix: "sec"
                    onAdjusted: value => MediaService.setPresentationTimeout(value * 1000)
                }
                SettingsPage.ChoiceRow {
                    title: "Player priority"
                    detail: "Initial player"
                    options: [{ id: "keep", label: "Keep selected" }, { id: "playing", label: "Prefer playing" }]
                    current: Config.media.preferPlaying ? "playing" : "keep"
                    onChosen: id => MediaService.setPreferPlaying(id === "playing")
                }
            }
            SettingsPage.ResetRow { onReset: MediaService.resetPreferences() }
        }
    }
}
