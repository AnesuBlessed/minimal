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
            title: "Minimal shell"
            detail: "Wallpaper-derived semantic colors"
            checked: Config.appearance.wallpaperPaletteEnabled
            onToggled: enabled => AppearanceService.setMinimalPaletteEnabled(enabled)
        }
        SettingsPage.ToggleRow {
            title: "Hyprlock"
            detail: "Minimal palette, wallpaper, and lock layout"
            checked: Config.externalThemes.hyprlockEnabled
            toggleAvailable: !AppearanceService.changingIntegration
            onToggled: enabled => AppearanceService.setHyprlockEnabled(enabled)
        }
        SettingsPage.ToggleRow {
            title: "Terminal tools"
            detail: "Kitty, Starship, and Fastfetch palettes"
            checked: AppearanceService.terminalThemesEnabled
            toggleAvailable: AppearanceService.terminalThemesReady
                && !AppearanceService.changingIntegration
            onToggled: enabled => AppearanceService.setTerminalThemesEnabled(enabled)
        }
    }

    SettingsPage.GroupLabel { text: "Manual · Minimal leaves these untouched" }
    SettingsPage.SettingsGroup {
        Repeater {
            model: [
                { name: "Hyprland", detail: "Window borders and compositor colors" },
                { name: "GTK / Thunar", detail: "Application toolkit theme" },
                { name: "Qt", detail: "Qt application color scheme" }
            ]
            delegate: SettingsPage.SettingsRow {
                required property var modelData
                required property int index
                divider: index > 0
                title: modelData.name
                detail: modelData.detail
                Text {
                    text: "Manual"
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                }
            }
        }
    }

    SettingsPage.InfoStrip {
        Layout.fillWidth: true
        glyph: Icons.info
        message: "Managed targets are reversible."
    }
}
