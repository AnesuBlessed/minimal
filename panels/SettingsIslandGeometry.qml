import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2

    RowLayout {
        Layout.fillWidth: true
        TextButton {
            text: "‹ Back"
            onClicked: page.islandEditor = "overview"
        }
        Item { Layout.fillWidth: true }
        SettingsChoice {
            Layout.preferredWidth: 78
            label: "Resting"
            selected: page.pillPreviewMode === "rest"
            onActivated: page.pillPreviewMode = "rest"
        }
        SettingsChoice {
            Layout.preferredWidth: 78
            label: "Hover"
            selected: page.pillPreviewMode === "hover"
            onActivated: page.pillPreviewMode = "hover"
        }
        SettingsChoice {
            Layout.preferredWidth: 78
            label: "Expanded"
            selected: page.pillPreviewMode === "expanded"
            onActivated: page.pillPreviewMode = "expanded"
        }
    }

    SettingsPage.SettingsCard {
        Layout.fillWidth: true
        title: page.pillPreviewMode === "rest"
            ? "Resting size" : page.pillPreviewMode === "hover"
                ? "Hover size" : "Expanded size"
        detail: page.pillPreviewMode === "expanded"
            ? "Width and layout scale for every expanded page"
            : "Width and height for this Island state"
        contentHeight: 52
        ColumnLayout {
            anchors.fill: parent
            spacing: Theme.space2
            SettingsPage.MetricRow {
                visible: page.pillPreviewMode === "rest"
                Layout.fillWidth: true
                label: "Resting width"
                value: Config.island.dormantWidth
                from: 150; to: 320
                displayPercent: true
                onAdjusted: value => AppearanceService
                    .setIslandMetric("dormantWidth", value)
            }
            SettingsPage.MetricRow {
                visible: page.pillPreviewMode === "hover"
                Layout.fillWidth: true
                label: "Hover width"
                value: Config.island.hoverWidth
                from: 470; to: 760
                displayPercent: true
                onAdjusted: value => AppearanceService
                    .setIslandMetric("hoverWidth", value)
            }
            SettingsPage.MetricRow {
                visible: page.pillPreviewMode === "expanded"
                Layout.fillWidth: true
                label: "Expanded width"
                value: Config.island.expandedWidth
                from: 620; to: 900
                displayPercent: true
                applyOnRelease: true
                onAdjusted: value => AppearanceService
                    .setIslandMetric("expandedWidth", value)
            }
            SettingsPage.MetricRow {
                visible: page.pillPreviewMode === "expanded"
                Layout.fillWidth: true
                label: "Expanded scale"
                value: Config.island.expandedScale * 100
                from: 80; to: 120; suffix: "%"
                applyOnRelease: true
                onAdjusted: value => AppearanceService
                    .setIslandMetric("expandedScale", value)
            }
            SettingsPage.MetricRow {
                visible: page.pillPreviewMode === "rest"
                Layout.fillWidth: true
                label: "Resting height"
                value: Config.island.restHeightIncrease
                from: 0; to: 32
                displayPercent: true
                onAdjusted: value => AppearanceService
                    .setIslandMetric("restHeightIncrease", value)
            }
            SettingsPage.MetricRow {
                visible: page.pillPreviewMode === "hover"
                Layout.fillWidth: true
                label: "Hover height"
                value: Config.island.hoverHeightIncrease
                from: 0; to: 32
                displayPercent: true
                onAdjusted: value => AppearanceService
                    .setIslandMetric("hoverHeightIncrease", value)
            }
        }
    }
}
