import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import "../components"
import "../core"
import "../services"

Item {
    id: root

    property var monitor
    property string section: "appearance"
    property string sectionQuery: ""
    property string pillPreviewMode: "rest"
    readonly property bool contentScaleSynced: pillPreviewMode === "rest"
        ? Config.island.restScaleSynced
        : pillPreviewMode === "hover" && Config.island.hoverScaleSynced
    property string islandEditor: "overview"
    property bool accentPaletteOpen: false
    // One disclosure state for the visible page; search opens it so that
    // matches inside Advanced are on screen.
    property bool advancedOpen: false
    property string stagedAccent: Config.appearance.themeSourceColor
    property string pickedAccent: ""
    property string weatherNameDraft: Config.weather.locationName
    readonly property bool weatherDraftValid: weatherNameDraft.trim().length > 0
        && weatherNameDraft.trim().length <= 100
        && !WeatherService.geocoding

    function revealSettingsSection(top: real, itemHeight: real): void {
        if (top < sectionScroll.contentY) sectionScroll.contentY = Math.max(0, top)
        else if (top + itemHeight > sectionScroll.contentY + sectionScroll.height)
            sectionScroll.contentY = Math.max(0, Math.min(sectionScroll.contentHeight - sectionScroll.height,
                top + itemHeight - sectionScroll.height))
    }
    function saveWeatherLocation(): void {
        WeatherService.saveLocation(weatherNameDraft)
    }
    // "no window for 10 minutes" — short enough for a Settings row.
    function residentAgeLabel(seconds: real): string {
        const total = Math.max(0, Math.round(Number(seconds) || 0))
        if (total < 60)
            return "under a minute"
        if (total < 3600) {
            const minutes = Math.round(total / 60)
            return minutes + (minutes === 1 ? " minute" : " minutes")
        }
        const hours = Math.floor(total / 3600)
        return hours + (hours === 1 ? " hour" : " hours")
    }
    // The confirmation banner outlives the visible display section.
    readonly property var displayController: displaysLoader.item?.controller ?? null
    readonly property bool livePreviewActive: section === "island"
        && (islandEditor === "geometry" || islandEditor === "content")
        && pillPreviewMode !== "expanded"
    function setIslandSpacing(context: string, value: real): void {
        pillPreviewMode = context
        SettingsStore.setIslandMetric(context + "ItemSpacing", value)
    }
    function pickAccentFromScreen(): void {
        if (!accentPicker.running) {
            pickedAccent = ""
            accentPicker.command = ["hyprpicker", "--format", "hex", "--no-fancy",
                "--lowercase-hex"]
            accentPicker.running = true
        }
    }
    property Process accentPicker: Process {
        stdout: StdioCollector { onStreamFinished: root.pickedAccent = text.trim() }
        onExited: code => {
            if (code === 0 && /^#[0-9a-fA-F]{6}$/.test(root.pickedAccent))
                AppearanceService.setThemeSourceColor(
                    root.pickedAccent.toLowerCase(), true)
        }
    }
    onSectionChanged: {
        advancedOpen = sectionQuery.trim().length > 0
        accentPaletteOpen = false
        searchInput.text = ""
        sectionQuery = ""
        if (section !== "island")
            islandEditor = "overview"
        Qt.callLater(() => settingsScroll.contentY = 0)
    }
    onSectionQueryChanged: if (sectionQuery.trim().length > 0) advancedOpen = true
    onIslandEditorChanged: Qt.callLater(() => settingsScroll.contentY = 0)
    // `keywords` lets search find settings that live inside a page.
    readonly property var sections: [
        { id: "appearance", icon: Icons.palette, label: "Appearance", group: "Personalization",
            subtitle: "Theme, color, and surfaces",
            keywords: "theme mode dark light color accent source opacity material glass solid color style matugen scheme palette" },
        { id: "wallpaper", file: "SettingsWallpaper.qml", icon: Icons.image, label: "Wallpaper", group: "Personalization",
            subtitle: "Library, palette, and transitions",
            keywords: "transition duration picker layout login screen video sddm library displays" },
        { id: "island", icon: Icons.panelTop, label: "Island & Motion", group: "Personalization",
            subtitle: "Size, content, and motion",
            keywords: "size live edit content resting hover placement gap style floating attached clock 24 hour reduce motion border thickness auto hide lip density corners animation" },
        { id: "dashboard", file: "SettingsDashboard.qml", icon: Icons.layoutDashboard, label: "Dashboard", group: "Personalization",
            subtitle: "Overview sections",
            keywords: "overview sections calendar weather location city media system quick strip" },
        { id: "displays", icon: Icons.monitor, label: "Displays", group: "System",
            subtitle: "Monitors and Island routing",
            keywords: "monitor scale resolution refresh rate orientation rotate arrange position coordinates mirror disable restore profile layout island placement night light warm blue light sunset hyprsunset" },
        { id: "idle", file: "SettingsIdle.qml", icon: Icons.coffee, label: "Power & Idle", group: "System",
            subtitle: "Power modes, battery, and sleep",
            keywords: "keep awake hypridle dim lock display off suspend hibernate brightness power mode profile performance balanced saver battery charge limit threshold conservation care tlp" },
        { id: "apps", file: "SettingsApps.qml", icon: Icons.layers, label: "Background apps", group: "System",
            subtitle: "Close apps left running after their window closes",
            keywords: "resident unused steam bionic lm studio close terminate background tray memory swap helpers" },
        { id: "notifications", file: "SettingsNotifications.qml", icon: Icons.bell, label: "Notifications", group: "System",
            subtitle: "Alerts and history",
            keywords: "do not disturb dnd banners critical alerts timeout time history" },
        { id: "sounds", file: "SettingsSounds.qml", icon: Icons.volume, label: "Sounds", group: "System",
            subtitle: "Event sounds and their level",
            keywords: "sound chime tone beep volume keys tick notification critical screenshot shutter recording charger power battery lock unlock login usb bluetooth device error silent mute" },
        { id: "media", file: "SettingsMedia.qml", icon: Icons.music, label: "Media", group: "System",
            subtitle: "Now playing in the Island",
            keywords: "track change presentation hover artwork player priority playing" },
        { id: "shortcuts", file: "SettingsShortcuts.qml", icon: Icons.keyboard, label: "Shortcuts", group: "System",
            subtitle: "Keybinds and actions",
            keywords: "keybinds keys bindings hyprland actions" },
        { id: "account", file: "SettingsAccount.qml", icon: Icons.user, label: "Account", group: "Other",
            subtitle: "Profile picture",
            keywords: "profile picture avatar photo" },
        { id: "integrations", file: "SettingsIntegrations.qml", icon: Icons.puzzle, label: "Integrations", group: "Other",
            subtitle: "Themes owned by Minimal",
            keywords: "hyprlock terminal kitty starship fastfetch gtk thunar qt hyprland palette" }
    ]
    readonly property var sectionGroups: {
        const groups = []
        for (const item of sections) {
            let group = groups.find(entry => entry.name === item.group)
            if (!group) {
                group = { name: item.group, items: [] }
                groups.push(group)
            }
            group.items.push(item)
        }
        return groups
    }
    readonly property var filteredGroups: {
        const query = sectionQuery.trim().toLowerCase()
        if (query.length === 0)
            return sectionGroups
        const groups = []
        for (const group of sectionGroups) {
            const items = group.items.filter(
                item => item.label.toLowerCase().includes(query)
                    || item.keywords.includes(query))
            if (items.length > 0)
                groups.push({ name: group.name, items: items })
        }
        return groups
    }
    readonly property var currentSection: sections.find(
        option => option.id === section) || sections[0]

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space2

        Rectangle {
            Layout.preferredWidth: Math.max(154, Math.min(188, root.width * 0.25))
            Layout.fillHeight: true
            radius: Theme.radiusMedium
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space2
                spacing: Theme.space2

                Rectangle {
                    id: searchBox
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.max(32, searchInput.font.pixelSize + 14)
                    radius: Theme.radiusSmall
                    color: Theme.fillSubtle
                    border.width: 1
                    border.color: searchInput.activeFocus ? Qt.alpha(Theme.primary, 0.72) : Theme.hairline

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.space2
                        anchors.verticalCenter: parent.verticalCenter
                        text: Icons.search
                        color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(12, true)
                    }
                    TextInput {
                        id: searchInput
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space2 + 18
                        anchors.rightMargin: Theme.space2
                        verticalAlignment: TextInput.AlignVCenter
                        activeFocusOnTab: true
                        Accessible.name: "Search settings"
                        color: Theme.surfaceText
                        selectionColor: Theme.primary
                        selectedTextColor: Theme.primaryText
                        selectByMouse: true
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(12, false)
                        onTextChanged: root.sectionQuery = text
                        Keys.onEscapePressed: {
                            text = ""
                            root.sectionQuery = ""
                            focus = false
                        }
                    }
                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.space2 + 18
                        anchors.verticalCenter: parent.verticalCenter
                        visible: searchInput.text.length === 0 && !searchInput.activeFocus
                        text: "Search settings"
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(12, false)
                    }
                    TapHandler {
                        onTapped: searchInput.forceActiveFocus()
                    }
                }

                Flickable {
                    id: sectionScroll
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentWidth: width
                    contentHeight: sectionList.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    WheelScrollHandler { scrollArea: sectionScroll }

                    ColumnLayout {
                        id: sectionList
                        width: sectionScroll.width
                        spacing: Theme.space1

                        Repeater {
                            model: root.filteredGroups
                            delegate: ColumnLayout {
                                id: sectionGroup
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    Layout.topMargin: sectionGroup.index === 0 ? 0 : Theme.space1
                                    Layout.leftMargin: Theme.space2
                                    Layout.bottomMargin: 2
                                    text: sectionGroup.modelData.name
                                    color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }

                                Repeater {
                                    model: sectionGroup.modelData.items
                                    delegate: Rectangle {
                                        id: sectionButton
                                        required property var modelData
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: Math.max(32, sectionLabel.implicitHeight + 10)
                                        activeFocusOnTab: true
                                        Accessible.role: Accessible.Button
                                        Accessible.name: modelData.label + " settings"
                                        Accessible.description: root.section === modelData.id ? "Current section" : "Open section"
                                        Accessible.onPressAction: root.section = modelData.id
                                        onActiveFocusChanged: if (activeFocus)
                                            root.revealSettingsSection(
                                                mapToItem(sectionList, 0, 0).y, height)
                                        radius: Theme.radiusSmall
                                        color: root.section === modelData.id
                                            ? Theme.fillSelected
                                            : sectionHover.hovered
                                                ? Theme.fillHover
                                                : "transparent"
                                        border.width: activeFocus ? 1 : 0
                                        border.color: Qt.alpha(Theme.primary, 0.78)

                                        Keys.onReturnPressed: root.section = modelData.id
                                        Keys.onEnterPressed: root.section = modelData.id
                                        Keys.onSpacePressed: root.section = modelData.id

                                        // The current section is marked in
                                        // shape as well as fill and weight,
                                        // so it reads without colour.
                                        Rectangle {
                                            visible: root.section === modelData.id
                                            anchors.left: parent.left
                                            anchors.leftMargin: 3
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 3
                                            height: 16
                                            radius: 1.5
                                            color: Theme.primary
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: Theme.space2
                                            anchors.rightMargin: Theme.space2
                                            spacing: Theme.space2
                                            Text {
                                                text: modelData.icon
                                                color: root.section === modelData.id
                                                    ? Theme.surfaceText
                                                    : Theme.surfaceVariantText
                                                font.family: Icons.family
                                                font.pixelSize: Config.island.expandedPixelSize(14, true)
                                            }
                                            Text {
                                                id: sectionLabel
                                                Layout.fillWidth: true
                                                text: modelData.label
                                                color: root.section === modelData.id
                                                    ? Theme.surfaceText : Theme.surfaceVariantText
                                                font.family: Config.appearance.fontFamily
                                                font.pixelSize: Config.island.expandedPixelSize(12, false)
                                                font.weight: root.section === modelData.id ? Font.DemiBold : Font.Normal
                                                elide: Text.ElideRight
                                            }
                                        }
                                        HoverHandler { id: sectionHover }
                                        TapHandler {
                                            onTapped: {
                                                sectionButton.forceActiveFocus()
                                                root.section = modelData.id
                                            }
                                        }
                                        Behavior on color {
                                            ColorAnimation { duration: Animations.fast }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            visible: SettingsStore.errorMessage.length > 0
                            Layout.fillWidth: true
                            text: SettingsStore.errorMessage
                            color: Theme.error
                            wrapMode: Text.WordWrap
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(9, false)
                        }

                        Text {
                            visible: root.filteredGroups.length === 0
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.space2
                            text: "No matching sections"
                            color: Qt.alpha(Theme.surfaceVariantText, 0.7)
                            wrapMode: Text.WordWrap
                            horizontalAlignment: Text.AlignHCenter
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(9, false)
                        }
                    }
                }
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                anchors.fill: parent
                spacing: Theme.space2

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.max(46, implicitHeight)
                    Layout.leftMargin: Theme.space2
                    spacing: Theme.space2
                    Rectangle {
                        Layout.preferredWidth: 34
                        Layout.preferredHeight: 34
                        radius: Theme.radiusSmall
                        color: Theme.fillSubtle
                        Text {
                            anchors.centerIn: parent
                            text: root.currentSection.icon
                            color: Theme.surfaceText
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            text: root.section !== "island" || root.islandEditor === "overview"
                                ? root.currentSection.label
                                : root.islandEditor === "geometry" ? "Island size"
                                : root.islandEditor === "content" ? "Island content"
                                : "Island placement"
                            color: Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(20, false)
                            font.weight: Font.DemiBold
                        }
                        Text {
                            Layout.fillWidth: true
                            text: root.currentSection.subtitle
                            color: Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(12, false)
                            elide: Text.ElideRight
                        }
                    }
                }

                // Confirmation stays visible while switching Settings sections;
                // the independent watchdog remains responsible if Settings closes.
                Rectangle {
                    Layout.fillWidth: true
                    visible: !!root.displayController && root.displayController.previewing
                    implicitHeight: previewBannerBody.implicitHeight + Theme.space2 * 2
                    Layout.minimumHeight: implicitHeight
                    z: 1
                    radius: Theme.radiusMedium
                    color: Qt.alpha(Theme.warning, 0.12)
                    border.width: 1
                    border.color: Qt.alpha(Theme.warning, 0.5)
                    ColumnLayout {
                        id: previewBannerBody
                        anchors.fill: parent
                        anchors.margins: Theme.space2
                        spacing: Theme.space1
                        Text {
                            Layout.fillWidth: true
                            text: (root.displayController?.preview?.name || "Display") + "  ·  "
                                + (root.displayController?.previewDescription ?? "")
                            font.weight: Font.DemiBold
                            textFormat: Text.PlainText
                            color: Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(13, false)
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            text: root.displayController?.deciding
                                ? ((root.displayController?.queuedDecision || root.displayController?.operation) === "keep"
                                    ? "Saving display settings…" : "Restoring previous settings…")
                                : (root.displayController?.secondsLeft ?? 0) > 0
                                    ? "Previous settings return in " + root.displayController.secondsLeft
                                        + (root.displayController.secondsLeft === 1 ? " second" : " seconds")
                                        + " unless you keep this change."
                                    : "Preview ended. Checking display settings…"
                            textFormat: Text.PlainText
                            color: Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(10, false)
                            wrapMode: Text.WordWrap
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 3
                            radius: 2
                            color: Theme.hairline
                            Rectangle {
                                height: parent.height
                                radius: parent.radius
                                width: parent.width * Math.min(1, (root.displayController?.secondsLeft ?? 0) / 20)
                                color: Theme.warning
                            }
                        }
                        Text {
                            visible: (root.displayController?.message ?? "").length > 0
                            Layout.fillWidth: true
                            text: (root.displayController?.message ?? "")
                            textFormat: Text.PlainText
                            color: Theme.error
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(9, false)
                            wrapMode: Text.WordWrap
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            SettingsChoice {
                                objectName: "display-revert"
                                Layout.fillWidth: true
                                Layout.minimumHeight: 34
                                label: "Revert"
                                available: !!root.displayController && !root.displayController.deciding
                                onActivated: root.displayController?.decide("revert")
                            }
                            SettingsChoice {
                                objectName: "display-keep"
                                Layout.fillWidth: true
                                Layout.minimumHeight: 34
                                label: "Keep changes"
                                selected: true
                                available: !!root.displayController && !root.displayController.deciding
                                    && root.displayController.secondsLeft > 0
                                onActivated: root.displayController?.decide("keep")
                            }
                        }
                    }
                }

                Flickable {
                    id: settingsScroll
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentWidth: width
                    contentHeight: pageContent.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    WheelScrollHandler { scrollArea: settingsScroll }

                    ColumnLayout {
                        id: pageContent
                        width: parent.width
                        spacing: Theme.space2

                        Loader {
                            id: appearanceLoader
                            active: root.section === "appearance"
                            visible: root.section === "appearance"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        ChoiceRow {
                                            divider: false
                                            title: "Theme mode"
                                            options: [{ id: "dark", label: "Dark" }, { id: "light", label: "Light" }]
                                            current: Config.appearance.mode
                                            onChosen: id => AppearanceService.setMode(id)
                                        }
                                        SettingsRow {
                                            title: "Theme source"
                                            detail: root.accentPaletteOpen
                                                ? "Pick a color, then select it"
                                                : (Config.appearance.themeSourceMode === "wallpaper"
                                                    ? "From the wallpaper" : "Custom color")
                                                    + " · updates Minimal and enabled integrations live"
                                            stacked: true
                                            ColumnLayout { Layout.fillWidth: true; spacing: Theme.space2
                                                RowLayout { Layout.fillWidth: true; spacing: Theme.space2
                                                    AccentSwatch { swatchColor: Theme.primary; glyph: Icons.palette; selected: Config.appearance.themeSourceMode === "wallpaper"; onActivated: AppearanceService.setThemeSourceWallpaper() }
                                                    Repeater { model: SettingsStore.themePresetColors; delegate: AccentSwatch { required property string modelData; swatchColor: modelData; selected: Config.appearance.themeSourceMode === "color" && Config.appearance.themeSourceColor === modelData; onActivated: AppearanceService.setThemeSourceColor(modelData, false) } }
                                                    Repeater { model: Config.appearance.customThemeColors; delegate: AccentSwatch { required property string modelData; swatchColor: modelData; selected: Config.appearance.themeSourceMode === "color" && Config.appearance.themeSourceColor === modelData; onActivated: AppearanceService.setThemeSourceColor(modelData, true) } }
                                                    AccentSwatch { swatchColor: Theme.primary; glyph: Icons.plus; selected: accentPaletteOpen; onActivated: { root.stagedAccent = Config.appearance.themeSourceColor; root.accentPaletteOpen = !root.accentPaletteOpen } }
                                                    Item { Layout.fillWidth: true }
                                                }
                                                GridLayout { visible: root.accentPaletteOpen; Layout.alignment: Qt.AlignHCenter; columns: 9; columnSpacing: 4; rowSpacing: 4
                                                    Repeater {
                                                        objectName: "accent-palette"
                                                        model: root.accentPaletteOpen ? [
                                                            "#1d4ed8", "#2563eb", "#3b82f6", "#60a5fa", "#93c5fd",
                                                            "#047857", "#059669", "#10b981", "#34d399", "#6ee7b7",
                                                            "#ca8a04", "#eab308", "#facc15", "#fde047", "#fef08a",
                                                            "#c2410c", "#ea580c", "#f97316", "#fb923c", "#fdba74",
                                                            "#be123c", "#e11d48", "#f43f5e", "#fb7185", "#fda4af",
                                                            "#6d28d9", "#7c3aed", "#8b5cf6", "#a78bfa", "#c4b5fd",
                                                            "#713f12", "#854d0e", "#a16207", "#b45309", "#d6a96c",
                                                            "#111827", "#374151", "#6b7280", "#9ca3af", "#d1d5db",
                                                            "#f9fafb", "#e5e7eb", "#cbd5e1", "#94a3b8", "#475569"
                                                        ] : []
                                                        delegate: AccentPaletteSwatch { required property string modelData; swatchColor: modelData; selected: Config.appearance.themeSourceMode === "color" && Config.appearance.themeSourceColor === modelData; onActivated: AppearanceService.setThemeSourceColor(modelData, true) }
                                                    }
                                                }
                                                RowLayout { visible: root.accentPaletteOpen; Layout.fillWidth: true
                                                    Rectangle { Layout.preferredWidth: 36; Layout.preferredHeight: 28; radius: Theme.radiusSmall; color: /^#[0-9a-fA-F]{6}$/.test(accentHex.text) ? accentHex.text : Theme.primary; border.width: Config.island.expandedItemBordersEnabled ? 1 : 0; border.color: Qt.alpha(Theme.outlineVariant, 0.72) }
                                                    TextInput {
                                                        id: accentHex
                                                        Layout.fillWidth: true
                                                        text: ""
                                                        selectByMouse: true
                                                        color: Theme.surfaceText
                                                        font.family: Config.appearance.monoFontFamily
                                                        font.pixelSize: Config.island.expandedPixelSize(10, false)
                                                        validator: RegularExpressionValidator {
                                                            regularExpression: /#[0-9a-fA-F]{6}/
                                                        }
                                                        Text { anchors.verticalCenter: parent.verticalCenter; visible: !accentHex.text && !accentHex.activeFocus; text: "Enter hex value"; color: Theme.surfaceVariantText; font: accentHex.font }
                                                        onTextEdited: if (/^#[0-9a-fA-F]{6}$/.test(text)) root.stagedAccent = text.toLowerCase()
                                                    }
                                                    TextButton { compact: true; text: "Pick"; onClicked: root.pickAccentFromScreen() }
                                                    TextButton { compact: true; text: "Cancel"; onClicked: { root.stagedAccent=Config.appearance.themeSourceColor; root.accentPaletteOpen=false } }
                                                    TextButton { compact: true; text: "Select"; enabled: /^#[0-9a-fA-F]{6}$/.test(accentHex.text); onClicked: { AppearanceService.setThemeSourceColor(root.stagedAccent, true); root.accentPaletteOpen=false } }
                                                }
                                            }
                                        }
                                        SliderRow {
                                            title: "Surface opacity"
                                            detail: "Panels and the Island"
                                            from: 0.72
                                            to: 1
                                            stepSize: 0.01
                                            displayScale: 100
                                            suffix: "%"
                                            value: Config.appearance.surfaceOpacity
                                            onAdjusted: value => AppearanceService.setSurfaceOpacity(value)
                                        }
                                    }

                                    InfoStrip {
                                        Layout.fillWidth: true
                                        visible: message.length > 0
                                        glyph: AppearanceService.errorMessage.length > 0 ? Icons.circleAlert : Icons.palette
                                        error: AppearanceService.errorMessage.length > 0
                                        message: AppearanceService.errorMessage.length > 0
                                            ? AppearanceService.errorMessage : AppearanceService.statusMessage
                                    }

                                    SettingsAdvanced {
                                        open: root.advancedOpen
                                        onToggled: root.advancedOpen = !root.advancedOpen
                                        summary: "Material, color style"
                                        SettingsGroup {
                                            ChoiceRow {
                                                divider: false
                                                title: "Material"
                                                detail: Config.appearance.material === "glass"
                                                    ? "Tinted translucent surfaces with compositor blur"
                                                    : "Minimal's original opaque surface treatment"
                                                options: [{ id: "solid", label: "Solid" }, { id: "glass", label: "Glass" }]
                                                current: Config.appearance.material
                                                onChosen: id => AppearanceService.setMaterial(id)
                                            }
                                            ToggleRow {
                                                title: "Turn off blur on battery"
                                                detail: "Saves GPU power; glass turns nearly opaque until AC power returns"
                                                checked: Config.appearance.blurOffOnBattery
                                                onToggled: enabled => SettingsStore.setBlurOffOnBattery(enabled)
                                            }
                                            SettingsRow {
                                                title: "Color style"
                                                detail: AppearanceService.changingScheme
                                                    ? "Generating a new palette…"
                                                    : "How Matugen interprets the theme source"
                                                stacked: true
                                                GridLayout {
                                                    Layout.fillWidth: true
                                                    columns: 5
                                                    columnSpacing: Theme.space1
                                                    rowSpacing: Theme.space1
                                                    Repeater {
                                                        model: [
                                                            { id: "scheme-content", label: "Content" },
                                                            { id: "scheme-tonal-spot", label: "Tonal" },
                                                            { id: "scheme-vibrant", label: "Vibrant" },
                                                            { id: "scheme-monochrome", label: "Monochrome" },
                                                            { id: "scheme-expressive", label: "Expressive" },
                                                            { id: "scheme-fidelity", label: "Fidelity" },
                                                            { id: "scheme-fruit-salad", label: "Fruit salad" },
                                                            { id: "scheme-neutral", label: "Neutral" },
                                                            { id: "scheme-rainbow", label: "Rainbow" }
                                                        ]
                                                        delegate: SettingsChoice {
                                                            required property var modelData
                                                            Layout.fillWidth: true
                                                            compact: true
                                                            label: modelData.label
                                                            selected: Config.wallpaper.scheme === modelData.id
                                                            available: !AppearanceService.changingScheme
                                                            onActivated: AppearanceService.setScheme(modelData.id)
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Loader {
                            // Each section uses the shared row types below. Compile only
                            // the one being visited. Displays keeps its own preview lifetime.
                            id: sectionLoader
                            Layout.fillWidth: true
                            visible: status === Loader.Ready
                            readonly property string file: {
                                if (root.section === "island") {
                                    switch (root.islandEditor) {
                                    case "overview": return "SettingsIsland.qml"
                                    case "geometry": return "SettingsIslandGeometry.qml"
                                    case "placement": return "SettingsIslandPlacement.qml"
                                    case "content": return "SettingsIslandContent.qml"
                                    }
                                }
                                return root.currentSection.file || ""
                            }
                            onFileChanged: {
                                if (file)
                                    setSource(Qt.resolvedUrl(file), { page: root })
                                else
                                    source = ""
                            }
                        }
                        InfoStrip {
                            visible: sectionLoader.status === Loader.Error
                            Layout.fillWidth: true
                            error: true
                            glyph: Icons.info
                            message: "Couldn’t load these settings."
                        }

                        // Kept while a scale preview is pending, so the banner above can
                        // confirm or revert it from any section.
                        Loader {
                            id: displaysLoader
                            active: false
                            asynchronous: true
                            visible: root.section === "displays"
                            Layout.fillWidth: true

                            Binding {
                                target: displaysLoader
                                property: "active"
                                // Let the previous operation finish before releasing its controller.
                                delayed: true
                                value: root.section === "displays"
                                    || !!(root.displayController?.previewing || root.displayController?.inFlight)
                            }
                            // Use a URL so the five display controls are compiled only
                            // when this section is visited.
                            source: "SettingsDisplays.qml"
                            onLoaded: {
                                item.pageVisible = Qt.binding(() => root.visible)
                                item.advancedOpen = Qt.binding(() => root.advancedOpen)
                                item.advancedToggled.connect(() => root.advancedOpen = !root.advancedOpen)
                            }
                        }
                        InfoStrip {
                            visible: displaysLoader.visible && displaysLoader.status === Loader.Error
                            Layout.fillWidth: true
                            error: true
                            message: "Could not load display settings."
                        }

                    }
                }
            }
        }
    }

    // Quiet grouped list: one container per topic, rows split by hairlines.
    component SettingsGroup: Rectangle {
        id: group
        default property alias rows: groupRows.data
        Layout.fillWidth: true
        implicitHeight: groupRows.implicitHeight
        radius: Theme.radiusMedium
        color: Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Theme.hairline
        ColumnLayout {
            id: groupRows
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 0
        }
    }

    component GroupLabel: Text {
        Layout.fillWidth: true
        Layout.topMargin: Theme.space2
        Layout.leftMargin: Theme.space1
        color: Theme.surfaceText
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(13, false)
        font.weight: Font.DemiBold
    }

    // One setting: label and optional detail on the left, control on the
    // right. `stacked` places wide controls (grids, fields) under the label.
    component SettingsRow: Item {
        id: row
        property string title: ""
        property string detail: ""
        property bool divider: true
        property bool available: true
        property bool stacked: false
        property color detailColor: Theme.surfaceVariantText
        default property alias trailing: rowTrailing.data
        Layout.fillWidth: true
        implicitHeight: row.stacked
            ? rowText.implicitHeight + rowTrailing.implicitHeight + Theme.space2 * 3
            : Math.max(48, rowText.implicitHeight + Theme.space2 * 2,
                rowTrailing.implicitHeight + Theme.space2 * 2)
        opacity: available ? 1 : 0.42
        enabled: available

        Rectangle {
            visible: row.divider
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Theme.space3
            anchors.rightMargin: Theme.space3
            height: 1
            color: Theme.hairline
        }
        GridLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.space3
            anchors.rightMargin: Theme.space3
            anchors.topMargin: Theme.space2
            anchors.bottomMargin: Theme.space2
            columns: row.stacked ? 1 : 2
            columnSpacing: Theme.space3
            rowSpacing: Theme.space2
            ColumnLayout {
                id: rowText
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.alignment: Qt.AlignVCenter
                spacing: 1
                Text {
                    Layout.fillWidth: true
                    text: row.title
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall + 1, false)
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
                Text {
                    Layout.fillWidth: true
                    visible: row.detail.length > 0
                    text: row.detail
                    color: row.detailColor
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption + 1, false)
                    wrapMode: Text.WordWrap
                }
            }
            RowLayout {
                id: rowTrailing
                Layout.fillWidth: row.stacked
                Layout.alignment: row.stacked ? Qt.AlignLeft : (Qt.AlignRight | Qt.AlignVCenter)
                spacing: Theme.space1
            }
        }
    }

    // A row that opens a sub-editor.
    component SettingsLinkRow: SettingsRow {
        id: linkRow
        property string actionText: "Edit"
        signal activated()
        Rectangle {
            implicitWidth: linkLabel.implicitWidth + linkChevron.implicitWidth + Theme.space2 * 2 + 2
            implicitHeight: 26
            radius: Theme.radiusSmall
            color: linkHover.hovered || activeFocus ? Theme.fillHover : "transparent"
            border.width: activeFocus ? 1 : 0
            border.color: Qt.alpha(Theme.primary, 0.78)
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: linkRow.actionText + " " + linkRow.title
            Accessible.onPressAction: linkRow.activated()
            Keys.onReturnPressed: linkRow.activated()
            Keys.onEnterPressed: linkRow.activated()
            Keys.onSpacePressed: linkRow.activated()
            Row {
                anchors.centerIn: parent
                spacing: 2
                Text {
                    id: linkLabel
                    anchors.verticalCenter: parent.verticalCenter
                    text: linkRow.actionText
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                }
                Text {
                    id: linkChevron
                    anchors.verticalCenter: parent.verticalCenter
                    text: Icons.chevronRight
                    color: Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, true)
                }
            }
            HoverHandler { id: linkHover }
            TapHandler { onTapped: linkRow.activated() }
        }
    }

    component ToggleRow: SettingsRow {
        id: toggleRow
        property bool checked: false
        property bool toggleAvailable: true
        signal toggled(bool enabled)
        SettingsToggle {
            accessibleName: toggleRow.title
            checked: toggleRow.checked
            available: toggleRow.toggleAvailable
            onToggled: enabled => toggleRow.toggled(enabled)
        }
    }

    component StepRow: SettingsRow {
        id: stepRow
        property real value: 0
        property real from: 0
        property real to: 100
        property real stepSize: 1
        property string suffix: ""
        signal adjusted(real value)
        SettingsStepper {
            Layout.preferredWidth: implicitWidth
            accessibleName: stepRow.title
            from: stepRow.from
            to: stepRow.to
            value: stepRow.value
            stepSize: stepRow.stepSize
            suffix: stepRow.suffix
            available: stepRow.available
            onAdjusted: value => stepRow.adjusted(value)
        }
    }

    // Segmented choice: model entries are { id, label }.
    component ChoiceRow: SettingsRow {
        id: choiceRow
        property var options: []
        property string current: ""
        property bool choicesAvailable: true
        signal chosen(string id)
        Repeater {
            model: choiceRow.options
            delegate: SettingsChoice {
                required property var modelData
                compact: true
                label: modelData.label
                selected: choiceRow.current === modelData.id
                available: choiceRow.choicesAvailable && modelData.available !== false
                onActivated: choiceRow.chosen(modelData.id)
            }
        }
    }

    component SliderRow: SettingsRow {
        id: sliderRow
        property real value: 0
        property real from: 0
        property real to: 100
        property real stepSize: 1
        property real displayScale: 1
        property int decimals: 0
        property string suffix: ""
        property bool applyOnRelease: false
        signal adjusted(real value)
        SettingsSlider {
            id: rowSlider
            Layout.preferredWidth: 168
            accessibleName: sliderRow.title
            from: sliderRow.from
            to: sliderRow.to
            stepSize: sliderRow.stepSize
            value: sliderRow.value
            applyOnRelease: sliderRow.applyOnRelease
            valueText: (visualValue * sliderRow.displayScale).toFixed(sliderRow.decimals)
                + sliderRow.suffix
            onAdjusted: value => sliderRow.adjusted(value)
        }
        Text {
            Layout.preferredWidth: 44
            horizontalAlignment: Text.AlignRight
            text: (rowSlider.visualValue * sliderRow.displayScale).toFixed(sliderRow.decimals) + sliderRow.suffix
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.features: { "tnum": 1 }
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
    }

    // Collapsed by default; search results open it so matches are visible.
    component SettingsAdvanced: ColumnLayout {
        id: advanced
        property string summary: ""
        property bool open: false
        signal toggled()
        default property alias content: advancedBody.sourceComponent
        // Keep edits and in-flight display queries if the user collapses
        // this group. Leaving the section releases it with its page.
        onOpenChanged: if (open) advancedBody.active = true
        Layout.fillWidth: true
        Layout.topMargin: Theme.space1
        spacing: Theme.space2

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 34
            radius: Theme.radiusSmall
            color: advancedHover.hovered || activeFocus ? Theme.fillHover : "transparent"
            border.width: activeFocus ? 1 : 0
            border.color: Qt.alpha(Theme.primary, 0.78)
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: "Advanced settings"
            Accessible.description: advanced.open ? "Expanded" : "Collapsed"
            Accessible.onPressAction: advanced.toggled()
            Keys.onReturnPressed: advanced.toggled()
            Keys.onEnterPressed: advanced.toggled()
            Keys.onSpacePressed: advanced.toggled()
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.space2
                anchors.rightMargin: Theme.space2
                spacing: Theme.space2
                Text {
                    text: advanced.open ? Icons.chevronDown : Icons.chevronRight
                    color: Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, true)
                }
                Text {
                    text: "Advanced"
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    visible: !advanced.open
                    text: advanced.summary
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                    elide: Text.ElideRight
                }
                Item { Layout.fillWidth: advanced.open }
            }
            HoverHandler { id: advancedHover }
            TapHandler { onTapped: advanced.toggled() }
        }

        Loader {
            id: advancedBody
            objectName: "advanced-settings"
            active: false
            visible: advanced.open
            Layout.fillWidth: true
        }
    }

    component ResetRow: RowLayout {
        id: resetRow
        property bool available: true
        signal reset()
        Layout.fillWidth: true
        Layout.topMargin: Theme.space1
        Item { Layout.fillWidth: true }
        TextButton {
            compact: true
            text: "Reset page to defaults"
            enabled: resetRow.available
            opacity: enabled ? 1 : 0.42
            onClicked: resetRow.reset()
        }
    }

    component SettingsCard: Rectangle {
        id: card
        property string title: ""
        property string detail: ""
        property real contentHeight: 40
        property bool inlineLayout: false
        property bool headerToggleVisible: false
        property bool headerChecked: false
        property bool headerToggleAvailable: true
        signal headerToggled(bool enabled)
        default property alias content: contentHost.data
        implicitHeight: inlineLayout
            ? Math.max(cardHeader.implicitHeight, contentHeight) + Theme.space2 * 2
            : cardHeader.implicitHeight + contentHeight + Theme.space2 * 2
        radius: Theme.radiusMedium
        color: Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Theme.hairline

        GridLayout {
            anchors.fill: parent
            anchors.margins: Theme.space2
            columns: card.inlineLayout ? 2 : 1
            columnSpacing: Theme.space2
            rowSpacing: Theme.space1
            RowLayout {
                id: cardHeader
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: Theme.space2
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Text {
                        text: card.title
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                        font.weight: Font.Medium
                    }
                    Text {
                        Layout.fillWidth: true
                        text: card.detail
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        elide: Text.ElideRight
                    }
                }
                SettingsToggle {
                    accessibleName: card.title
                    visible: card.headerToggleVisible
                    checked: card.headerChecked
                    available: card.headerToggleAvailable
                    onToggled: enabled => card.headerToggled(enabled)
                }
            }
            Item {
                id: contentHost
                Layout.fillWidth: !card.inlineLayout
                Layout.preferredWidth: card.inlineLayout
                    ? Math.min(250, card.width * 0.52) : -1
                Layout.preferredHeight: card.contentHeight
                Layout.alignment: Qt.AlignVCenter
            }
        }
    }

    component AccentSwatch: Rectangle {
        id: swatch
        property color swatchColor: Theme.primary
        property string glyph: ""
        property bool selected: false
        signal activated()
        Layout.preferredWidth: 28
        Layout.preferredHeight: 28
        radius: width / 2
        color: swatch.swatchColor
        border.width: Config.island.expandedItemBordersEnabled ? (swatch.selected || swatch.activeFocus ? 2 : 1) : 0
        border.color: swatch.selected || swatch.activeFocus
            ? Theme.surfaceText : Qt.alpha(Theme.outlineVariant, 0.72)
        activeFocusOnTab: true

        Text {
            anchors.centerIn: parent
            visible: swatch.glyph.length > 0
            text: swatch.glyph
            color: Theme.foregroundFor(swatch.swatchColor)
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
        }
        Keys.onReturnPressed: swatch.activated()
        Keys.onEnterPressed: swatch.activated()
        Keys.onSpacePressed: swatch.activated()
        TapHandler {
            onTapped: {
                swatch.forceActiveFocus()
                swatch.activated()
            }
        }
    }

    component AccentPaletteSwatch: Rectangle {
        id: paletteSwatch
        property color swatchColor: Theme.primary
        property bool selected: false
        signal activated()
        Layout.preferredWidth: 31
        Layout.preferredHeight: 22
        radius: 5
        color: swatchColor
        border.width: Config.island.expandedItemBordersEnabled ? (selected || activeFocus ? 2 : 1) : 0
        border.color: selected || activeFocus ? Theme.surfaceText
            : Qt.alpha(Theme.outlineVariant, 0.72)
        activeFocusOnTab: true
        Keys.onReturnPressed: activated()
        Keys.onEnterPressed: activated()
        Keys.onSpacePressed: activated()
        TapHandler { onTapped: { paletteSwatch.forceActiveFocus(); paletteSwatch.activated() } }
    }

    component InfoStrip: Rectangle {
        id: infoStrip
        property string glyph: Icons.info
        property string message: ""
        property color accent: Theme.primary
        property bool error: false
        implicitHeight: Math.max(28, infoMessage.implicitHeight
            + Theme.space1 * 2)
        radius: Theme.radiusMedium
        color: "transparent"
        border.width: 0

        RowLayout {
            anchors.fill: parent
            anchors.margins: Theme.space2
            spacing: Theme.space2
            Text {
                text: infoStrip.glyph
                color: infoStrip.error ? Theme.error : Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
            }
            Text {
                id: infoMessage
                Layout.fillWidth: true
                text: infoStrip.message
                color: infoStrip.error ? Theme.error : Theme.surfaceVariantText
                wrapMode: Text.WordWrap
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            }
        }
    }

    component MetricRow: RowLayout {
        id: metric
        property string label: ""
        property real value: 0
        property real from: 0
        property real to: 100
        property bool available: true
        property bool editable: false
        property string suffix: " px"
        property bool displayPercent: false
        property bool applyOnRelease: false
        property real valueWidth: 44
        property real sliderWidth: 164
        signal adjusted(real value)
        enabled: available
        opacity: available ? 1 : 0.38
        spacing: Theme.space2
        Text {
            Layout.fillWidth: true
            text: metric.label
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
            elide: Text.ElideRight
        }
        SettingsSlider {
            id: metricSlider
            accessibleName: metric.label
            Layout.preferredWidth: metric.sliderWidth
            Layout.maximumWidth: metric.sliderWidth
            from: metric.from
            to: metric.to
            value: metric.value
            available: metric.available
            stepSize: 1
            applyOnRelease: metric.applyOnRelease
            valueText: metric.displayPercent
                ? Math.round((visualValue - metric.from) / (metric.to - metric.from) * 100) + "%"
                : Math.round(visualValue) + metric.suffix.trim()
            onAdjusted: value => metric.adjusted(value)
        }
        Rectangle {
            visible: !metric.editable
            Layout.preferredWidth: metric.valueWidth
            Layout.preferredHeight: 22
            radius: Theme.radiusSmall
            color: "transparent"
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: metric.displayPercent
                    ? Math.round((metricSlider.visualValue - metric.from)
                        / (metric.to - metric.from) * 100) + "%"
                    : Math.round(metricSlider.visualValue) + metric.suffix
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.features: { "tnum": 1 }
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            }
        }
        Rectangle {
            visible: metric.editable
            Layout.preferredWidth: visible ? metric.valueWidth : 0
            Layout.preferredHeight: 22
            radius: Theme.radiusSmall
            color: valueInput.activeFocus ? Theme.fillHover : Theme.fillSubtle
            border.width: 1
            border.color: valueInput.activeFocus ? Theme.primary : Theme.hairline

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.space1
                anchors.rightMargin: Theme.space1
                spacing: 2
                TextInput {
                    id: valueInput
                    property bool cancelEdit: false
                    Layout.fillWidth: true
                    color: Theme.surfaceText
                    selectionColor: Theme.primaryContainer
                    selectedTextColor: Theme.primaryContainerText
                    horizontalAlignment: TextInput.AlignRight
                    verticalAlignment: TextInput.AlignVCenter
                    selectByMouse: true
                    inputMethodHints: Qt.ImhDigitsOnly
                    validator: IntValidator {
                        bottom: Math.ceil(metric.from)
                        top: Math.floor(metric.to)
                    }
                    font.family: Config.appearance.monoFontFamily
                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                    font.weight: Font.DemiBold
                    function restoreValue(): void {
                        text = Math.round(metric.value).toString()
                    }
                    function commitValue(): void {
                        const nextValue = Number(text)
                        if (acceptableInput && Number.isFinite(nextValue))
                            metric.adjusted(nextValue)
                    }
                    onActiveFocusChanged: {
                        if (activeFocus)
                            selectAll()
                        else {
                            if (!cancelEdit)
                                commitValue()
                            cancelEdit = false
                            restoreValue()
                        }
                    }
                    onAccepted: focus = false
                    Keys.onEscapePressed: event => {
                        cancelEdit = true
                        focus = false
                        event.accepted = true
                    }
                    Component.onCompleted: restoreValue()
                }
                Connections {
                    target: metric
                    function onValueChanged(): void {
                        if (!valueInput.activeFocus)
                            valueInput.restoreValue()
                    }
                }
                Text {
                    text: metric.suffix.trim()
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(9, false)
                }
            }

            Behavior on color { ColorAnimation { duration: Animations.fast } }
            Behavior on border.color { ColorAnimation { duration: Animations.fast } }
        }
    }

    component WeatherField: Rectangle {
        id: weatherField
        property string label: ""
        property string value: ""
        signal edited(string value)
        implicitHeight: 32
        radius: Theme.radiusSmall
        color: weatherInput.activeFocus
            ? Qt.alpha(Theme.primaryContainer, 0.36)
            : Qt.alpha(Theme.surfaceContainerHigh, 0.60)
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: weatherInput.activeFocus
            ? Theme.primary : Qt.alpha(Theme.outlineVariant, 0.42)

        TextInput {
            id: weatherInput
            anchors.fill: parent
            anchors.leftMargin: Theme.space2
            anchors.rightMargin: Theme.space2
            text: weatherField.value
            color: Theme.surfaceText
            selectionColor: Theme.primaryContainer
            selectedTextColor: Theme.primaryContainerText
            verticalAlignment: TextInput.AlignVCenter
            selectByMouse: true
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
            onTextEdited: weatherField.edited(text)
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: weatherInput.text.length === 0
                    && !weatherInput.activeFocus
                text: weatherField.label
                color: Theme.surfaceVariantText
                font: weatherInput.font
            }
        }
    }

    component PreferenceToggleRow: RowLayout {
        id: preference
        property string label: ""
        property bool checked: false
        property bool available: true
        signal toggled(bool enabled)
        enabled: available
        opacity: available ? 1 : 0.42
        spacing: Theme.space2
        Text {
            Layout.fillWidth: true
            text: preference.label
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
            elide: Text.ElideRight
        }
        SettingsToggle {
            accessibleName: preference.label
            checked: preference.checked
            available: preference.available
            onToggled: enabled => preference.toggled(enabled)
        }
    }
}
