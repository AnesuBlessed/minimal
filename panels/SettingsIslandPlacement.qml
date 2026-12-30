import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2

    TextButton {
        text: "‹ Back"
        onClicked: page.islandEditor = "overview"
    }

    SettingsPage.SettingsCard {
        Layout.fillWidth: true
        title: "Screen placement"
        detail: "Placement and workspace gap"
        contentHeight: 52
        ColumnLayout {
            anchors.fill: parent
            spacing: Theme.space2
            SettingsPage.MetricRow {
                Layout.fillWidth: true
                label: "Top gap"
                value: Config.island.topMargin
                from: 0; to: 16
                available: !Config.appearance.islandAttached
                onAdjusted: value => AppearanceService
                    .setIslandMetric("topMargin", value)
            }
            SettingsPage.MetricRow {
                Layout.fillWidth: true
                label: "Workspace clearance"
                value: Config.island.reservedSpace
                from: 20; to: 52
                onAdjusted: value => AppearanceService
                    .setIslandMetric("reservedSpace", value)
            }
        }
    }
}
