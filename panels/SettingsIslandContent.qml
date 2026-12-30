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
            Layout.preferredWidth: 84
            label: "Resting"
            selected: page.pillPreviewMode === "rest"
            onActivated: page.pillPreviewMode = "rest"
        }
        SettingsChoice {
            Layout.preferredWidth: 84
            label: "Hover"
            selected: page.pillPreviewMode === "hover"
            onActivated: page.pillPreviewMode = "hover"
        }
        SettingsChoice {
            Layout.preferredWidth: 84
            label: "Expanded"
            selected: page.pillPreviewMode === "expanded"
            onActivated: page.pillPreviewMode = "expanded"
        }
    }

    // The resting Island chooses its own slot, so there is
    // nothing to arrange; explain what it will show instead.
    SettingsPage.SettingsCard {
        visible: page.pillPreviewMode === "rest"
        Layout.fillWidth: true
        title: "Resting Island"
        detail: "The clock, plus whichever one thing matters right now"
        contentHeight: restSlotExplainer.implicitHeight
        Text {
            id: restSlotExplainer
            anchors.left: parent.left
            anchors.right: parent.right
            text: "Shown in this order of priority: screen recording, "
                + "playing media, low battery (20% or less), keep awake, "
                + "then the weather. With none of these, only the clock shows."
            wrapMode: Text.WordWrap
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
        }
    }

    SettingsPage.SettingsCard {
        visible: page.pillPreviewMode === "hover"
        Layout.fillWidth: true
        title: "Hover Island items"
        detail: "Drag items into slots, between slots, or into remove"
        contentHeight: 224
        Loader {
            objectName: "hover-order-editor"
            anchors.fill: parent
            // The slot delegates and drag handlers only apply to Hover.
            readonly property bool editing: page.pillPreviewMode === "hover"
            onEditingChanged: {
                if (editing)
                    setSource(Qt.resolvedUrl("IslandOrderEditor.qml"), { context: "hover" })
                else
                    source = ""
            }
        }
    }

    SettingsPage.SettingsCard {
        Layout.fillWidth: true
        title: page.pillPreviewMode === "rest"
            ? "Resting spacing & scale"
            : page.pillPreviewMode === "hover"
                ? "Hover spacing & scale"
                : "Expanded font & top icons"
        detail: page.pillPreviewMode === "rest"
            ? "Tune resting spacing, text, and icon scale"
            : page.pillPreviewMode === "hover"
                ? "Adjust item gaps and outer padding independently"
                : "Size text and top navigation icons independently of layout scale"
        contentHeight: page.pillPreviewMode === "rest"
            ? 110 : page.pillPreviewMode === "hover" ? 140 : 84
        ColumnLayout {
            anchors.fill: parent
            spacing: Theme.space2
            SettingsPage.MetricRow {
                visible: page.pillPreviewMode !== "expanded"
                Layout.fillWidth: true
                label: "Item spacing"
                value: page.pillPreviewMode === "rest"
                    ? Config.island.restItemSpacing
                    : Config.island.hoverItemSpacing
                from: 2
                to: page.pillPreviewMode === "rest" ? 18 : 20
                onAdjusted: value => page.setIslandSpacing(
                    page.pillPreviewMode, value)
            }
            SettingsPage.MetricRow {
                visible: page.pillPreviewMode === "hover"
                Layout.fillWidth: true
                label: "Outer edge padding"
                value: Config.island.hoverEdgePadding
                from: 8; to: 48
                onAdjusted: value => SettingsStore
                    .setIslandMetric("hoverEdgePadding", value)
            }
            SettingsPage.PreferenceToggleRow {
                visible: page.pillPreviewMode !== "expanded"
                Layout.fillWidth: true
                label: "Sync font and icons"
                checked: page.pillPreviewMode === "rest"
                    ? Config.island.restScaleSynced
                    : Config.island.hoverScaleSynced
                onToggled: enabled => SettingsStore
                    .setIslandContentSync(
                        page.pillPreviewMode, enabled)
            }
            SettingsPage.MetricRow {
                Layout.fillWidth: true
                // Synced: one slider drives both, so show one.
                label: page.contentScaleSynced
                    ? "Text and icon size" : "Font size"
                value: (page.pillPreviewMode === "rest"
                    ? Config.island.restTextScale
                    : page.pillPreviewMode === "hover"
                        ? Config.island.hoverTextScale
                        : Config.island.expandedTextScale) * 100
                from: 80; to: 130; suffix: "%"
                onAdjusted: value => SettingsStore
                    .setIslandContentScale(
                        page.pillPreviewMode, "text", value)
            }
            SettingsPage.MetricRow {
                visible: !page.contentScaleSynced
                Layout.fillWidth: true
                label: page.pillPreviewMode === "expanded"
                    ? "Top icon size" : "Icon size"
                value: (page.pillPreviewMode === "rest"
                    ? Config.island.restIconScale
                    : page.pillPreviewMode === "hover"
                        ? Config.island.hoverIconScale
                        : Config.island.expandedIconScale) * 100
                from: 80; to: 130; suffix: "%"
                onAdjusted: value => SettingsStore
                    .setIslandContentScale(
                        page.pillPreviewMode, "icon", value)
            }
            SettingsPage.PreferenceToggleRow {
                visible: page.pillPreviewMode === "expanded"
                Layout.fillWidth: true
                label: "Show borders on cards and controls"
                checked: Config.island.expandedItemBordersEnabled
                onToggled: enabled => SettingsStore
                    .setExpandedItemBordersEnabled(enabled)
            }
        }
    }
}
