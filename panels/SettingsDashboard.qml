import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2

    SettingsPage.GroupLabel { text: "Overview sections · the center keeps Media or System" }
    SettingsPage.SettingsGroup {
        SettingsPage.ToggleRow {
            divider: false
            title: "Calendar, weather, and notification context"
            checked: Config.dashboard.showHero
            onToggled: enabled => SettingsStore.setDashboardSection("showHero", enabled)
        }
        SettingsPage.ToggleRow {
            title: "Media card"
            checked: Config.dashboard.showMedia
            onToggled: enabled => SettingsStore.setDashboardSection("showMedia", enabled)
        }
        SettingsPage.ToggleRow {
            title: "System health card"
            checked: Config.dashboard.showSystem
            onToggled: enabled => SettingsStore.setDashboardSection("showSystem", enabled)
        }
        SettingsPage.ToggleRow {
            title: "Quick status strip"
            checked: Config.dashboard.showQuickStrip
            onToggled: enabled => SettingsStore.setDashboardSection("showQuickStrip", enabled)
        }
    }

    SettingsPage.GroupLabel { text: "Weather" }
    SettingsPage.SettingsGroup {
        SettingsPage.SettingsRow {
            divider: false
            title: "Location"
            // Type a city name and save — Open-Meteo's geocoder resolves it.
            detail: WeatherService.geocoding
                ? "Finding '" + page.weatherNameDraft + "'…"
                : WeatherService.errorMessage.length > 0
                    ? WeatherService.errorMessage
                    : WeatherService.configured
                        ? "Saved: " + Config.weather.locationName
                        : "Type a city name — coordinates are found automatically"
            detailColor: WeatherService.errorMessage.length > 0 ? Theme.error : Theme.surfaceVariantText
            stacked: true
            SettingsPage.WeatherField {
                Layout.fillWidth: true
                label: "City name"
                value: page.weatherNameDraft
                onEdited: value => page.weatherNameDraft = value
                Keys.onReturnPressed: if (page.weatherDraftValid) page.saveWeatherLocation()
                Keys.onEnterPressed: if (page.weatherDraftValid) page.saveWeatherLocation()
            }
            TextButton {
                compact: true
                text: WeatherService.geocoding ? "Saving…" : "Save"
                enabled: page.weatherDraftValid
                onClicked: page.saveWeatherLocation()
            }
            TextButton {
                compact: true
                text: "Clear"
                enabled: WeatherService.configured && !WeatherService.geocoding
                onClicked: {
                    SettingsStore.clearWeatherLocation()
                    page.weatherNameDraft = ""
                }
            }
        }
    }

    SettingsPage.ResetRow { onReset: SettingsStore.resetDashboard() }
}
