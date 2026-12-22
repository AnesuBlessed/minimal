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
    // The Displays section is only built while open (or while a scale preview
    // is pending); its controller registers here for the confirmation banner.
    property var displayController: null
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
        { id: "wallpaper", icon: Icons.image, label: "Wallpaper", group: "Personalization",
            subtitle: "Library, palette, and transitions",
            keywords: "transition duration picker layout login screen video sddm library displays" },
        { id: "island", icon: Icons.panelTop, label: "Island & Motion", group: "Personalization",
            subtitle: "Size, content, and motion",
            keywords: "size live edit content resting hover placement gap style floating attached clock 24 hour reduce motion border thickness auto hide lip density corners animation" },
        { id: "dashboard", icon: Icons.layoutDashboard, label: "Dashboard", group: "Personalization",
            subtitle: "Overview sections",
            keywords: "overview sections calendar weather location city media system quick strip" },
        { id: "displays", icon: Icons.monitor, label: "Displays", group: "System",
            subtitle: "Monitors and Island routing",
            keywords: "monitor scale resolution refresh rate orientation rotate arrange position coordinates mirror disable restore profile layout island placement night light warm blue light sunset hyprsunset" },
        { id: "idle", icon: Icons.coffee, label: "Power & Idle", group: "System",
            subtitle: "Power modes, battery, and sleep",
            keywords: "keep awake hypridle dim lock display off suspend hibernate brightness power mode profile performance balanced saver battery charge limit threshold conservation care tlp" },
        { id: "apps", icon: Icons.layers, label: "Background apps", group: "System",
            subtitle: "Close apps left running after their window closes",
            keywords: "resident unused steam bionic lm studio close terminate background tray memory swap helpers" },
        { id: "notifications", icon: Icons.bell, label: "Notifications", group: "System",
            subtitle: "Alerts and history",
            keywords: "do not disturb dnd banners critical alerts timeout time history" },
        { id: "sounds", icon: Icons.volume, label: "Sounds", group: "System",
            subtitle: "Event sounds and their level",
            keywords: "sound chime tone beep volume keys tick notification critical screenshot shutter recording charger power battery lock unlock login usb bluetooth device error silent mute" },
        { id: "media", icon: Icons.music, label: "Media", group: "System",
            subtitle: "Now playing in the Island",
            keywords: "track change presentation hover artwork player priority playing" },
        { id: "shortcuts", icon: Icons.keyboard, label: "Shortcuts", group: "System",
            subtitle: "Keybinds and actions",
            keywords: "keybinds keys bindings hyprland actions" },
        { id: "account", icon: Icons.user, label: "Account", group: "Other",
            subtitle: "Profile picture",
            keywords: "profile picture avatar photo" },
        { id: "integrations", icon: Icons.puzzle, label: "Integrations", group: "Other",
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
                            active: root.section === "account"
                            visible: root.section === "account"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        RowLayout {
                                            Layout.fillWidth: true
                                            Layout.margins: Theme.space3
                                            spacing: Theme.space3
                                            Rectangle {
                                                Layout.preferredWidth: 48
                                                Layout.preferredHeight: 48
                                                radius: Theme.radiusMedium
                                                color: Theme.fillHover
                                                clip: true
                                                Image {
                                                    anchors.fill: parent
                                                    source: AvatarService.imageUrl
                                                    fillMode: Image.PreserveAspectCrop
                                                    asynchronous: true
                                                    cache: false
                                                    // A 48 px avatar; never decode the full photo.
                                                    sourceSize.width: 128
                                                    sourceSize.height: 128
                                                }
                                            }
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 1
                                                Text {
                                                    Layout.fillWidth: true
                                                    text: "Profile picture"
                                                    color: Theme.surfaceText
                                                    font.family: Config.appearance.fontFamily
                                                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                                                    font.weight: Font.Medium
                                                }
                                                Text {
                                                    Layout.fillWidth: true
                                                    text: "Lock screen, login, and account icons · PNG, JPEG, or WebP, cropped to a square"
                                                    color: Theme.surfaceVariantText
                                                    wrapMode: Text.WordWrap
                                                    font.family: Config.appearance.fontFamily
                                                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                                                }
                                            }
                                            TextButton {
                                                compact: true
                                                text: AvatarService.selecting ? "Choosing…" : "Change picture"
                                                busy: AvatarService.selecting
                                                onClicked: AvatarService.choose()
                                            }
                                        }
                                    }
                                    Text {
                                        visible: AvatarService.message.length > 0
                                        Layout.fillWidth: true
                                        Layout.leftMargin: Theme.space1
                                        text: AvatarService.message
                                        color: AvatarService.error || text.indexOf("could not") >= 0
                                            ? Theme.error : Theme.surfaceVariantText
                                        wrapMode: Text.WordWrap
                                        font.family: Config.appearance.fontFamily
                                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                                    }
                                }
                            }
                        }

                        Loader {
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
                                                    Repeater { model: ["#1d4ed8","#2563eb","#3b82f6","#60a5fa","#93c5fd", "#047857","#059669","#10b981","#34d399","#6ee7b7", "#ca8a04","#eab308","#facc15","#fde047","#fef08a", "#c2410c","#ea580c","#f97316","#fb923c","#fdba74", "#be123c","#e11d48","#f43f5e","#fb7185","#fda4af", "#6d28d9","#7c3aed","#8b5cf6","#a78bfa","#c4b5fd", "#713f12","#854d0e","#a16207","#b45309","#d6a96c", "#111827","#374151","#6b7280","#9ca3af","#d1d5db", "#f9fafb","#e5e7eb","#cbd5e1","#94a3b8","#475569"]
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
                            active: root.section === "idle"
                            visible: root.section === "idle"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2
                                    Component.onCompleted: {
                                        PowerProfileService.refreshStatus()
                                        BatteryCareService.refreshStatus(false)
                                    }

                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Keep awake"
                                            detail: "Pause every idle stage"
                                            checked: IdleService.inhibited
                                            onToggled: enabled => {
                                                if (enabled !== IdleService.inhibited)
                                                    IdleService.toggleInhibition()
                                            }
                                        }
                                    }

                                    GroupLabel { text: "Power" }
                                    SettingsGroup {
                                        ChoiceRow {
                                            divider: false
                                            title: "Power mode"
                                            detail: PowerProfileService.hint.length > 0 ? PowerProfileService.hint
                                                : PowerProfileService.backend.length > 0
                                                    ? "Served by " + PowerProfileService.backend
                                                    : "How hard the processor works"
                                            options: PowerProfileService.options.map(option =>
                                                ({ id: option.id, label: option.name, available: option.available }))
                                            current: PowerProfileService.available ? PowerProfileService.profileId : ""
                                            choicesAvailable: PowerProfileService.available
                                            onChosen: id => PowerProfileService.setProfileId(id)
                                        }
                                        ToggleRow {
                                            visible: PowerProfileService.available
                                            title: "Power saver effects"
                                            detail: "Dims the screen to " + Config.idle.saverBrightness
                                                + "% and pauses window animations; other modes undo it"
                                            checked: Config.idle.saverEffects
                                            onToggled: enabled => SettingsStore.setSaverEffects(enabled)
                                        }
                                        ChoiceRow {
                                            visible: BatteryService.available
                                            title: "Charge limit"
                                            detail: BatteryCareService.summary
                                            detailColor: BatteryCareService.error.length > 0
                                                ? Theme.error : Theme.surfaceVariantText
                                            options: BatteryCareService.options
                                            current: BatteryCareService.busy && BatteryCareService.pendingLimit.length > 0
                                                && BatteryCareService.pendingLimit !== "full"
                                                ? BatteryCareService.pendingLimit : BatteryCareService.limit
                                            choicesAvailable: BatteryCareService.supported && !BatteryCareService.busy
                                            onChosen: id => BatteryCareService.setLimit(id)
                                        }
                                        SettingsLinkRow {
                                            visible: BatteryService.available && BatteryCareService.limitActive
                                            title: "Charge to 100% once"
                                            detail: BatteryService.onBattery ? "Connect the charger first"
                                                : "For a long day away from power; the limit returns when you unplug"
                                            actionText: "Charge"
                                            available: !BatteryService.onBattery && !BatteryCareService.busy
                                            onActivated: BatteryCareService.fullChargeOnce()
                                        }
                                    }

                                    GroupLabel { text: "Idle sequence" }
                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Manage Hypridle timing"
                                            detail: IdleService.statusLabel
                                            checked: Config.idle.managed
                                            onToggled: enabled => IdleService.setManaged(enabled)
                                        }
                                        StepRow {
                                            title: "Dim screen after"
                                            value: Config.idle.dimMinutes
                                            from: 1; to: 999; suffix: "min"
                                            onAdjusted: value => IdleService.setMetric("dimMinutes", value)
                                        }
                                        StepRow {
                                            title: "Lock after"
                                            value: Config.idle.lockMinutes
                                            from: 1; to: 999; suffix: "min"
                                            onAdjusted: value => IdleService.setMetric("lockMinutes", value)
                                        }
                                        StepRow {
                                            title: "Display off after"
                                            value: Config.idle.displayOffMinutes
                                            from: 1; to: 999; suffix: "min"
                                            onAdjusted: value => IdleService.setMetric("displayOffMinutes", value)
                                        }
                                        StepRow {
                                            title: "Suspend after"
                                            value: Config.idle.suspendMinutes
                                            from: 1; to: 999; suffix: "min"
                                            onAdjusted: value => IdleService.setMetric("suspendMinutes", value)
                                        }
                                    }

                                    SettingsAdvanced {
                                        open: root.advancedOpen
                                        onToggled: root.advancedOpen = !root.advancedOpen
                                        summary: "Hibernate, dim level"
                                        SettingsGroup {
                                            StepRow {
                                                divider: false
                                                title: "Hibernate after"
                                                value: Config.idle.hibernateMinutes
                                                from: 1; to: 999; suffix: "min"
                                                onAdjusted: value => IdleService.setMetric("hibernateMinutes", value)
                                            }
                                            StepRow {
                                                title: "Dim brightness"
                                                detail: "Screen level while dimmed"
                                                value: Config.idle.dimPercent
                                                from: 5; to: 90; suffix: "%"
                                                onAdjusted: value => IdleService.setMetric("dimPercent", value)
                                            }
                                        }
                                        ResetRow { onReset: IdleService.resetPolicy() }
                                    }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "apps"
                            visible: root.section === "apps"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2
                                    Component.onCompleted: AppLifecycleService.refresh()

                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Close unused background apps"
                                            detail: "Close apps and helpers after " + Config.apps.graceMinutes
                                                + (Config.apps.graceMinutes === 1 ? " minute" : " minutes")
                                                + " idle without a window. "
                                                + "Audio and heavy disk activity delay cleanup."
                                            checked: Config.apps.closeUnused
                                            onToggled: enabled => {
                                                SettingsStore.setCloseUnusedApps(enabled)
                                                if (enabled)
                                                    AppLifecycleService.refresh()
                                            }
                                        }
                                        StepRow {
                                            title: "Wait before closing"
                                            detail: "Checks once a minute after the app has started"
                                            value: Config.apps.graceMinutes
                                            from: 1; to: 120; suffix: "min"
                                            onAdjusted: value =>
                                                SettingsStore.setAppGraceMinutes(value)
                                        }
                                    }

                                    GroupLabel { text: "Resident now" }
                                    SettingsGroup {
                                        SettingsRow {
                                            divider: false
                                            title: AppLifecycleService.statusLabel
                                            detail: AppLifecycleService.actionMessage.length > 0
                                                ? AppLifecycleService.actionMessage
                                                : "Only apps with no open window are listed"
                                            detailColor: AppLifecycleService.actionMessage.length > 0
                                                ? Theme.success : Theme.surfaceVariantText
                                            SettingsChoice {
                                                compact: true
                                                readonly property bool canClean: AppLifecycleService.enabled
                                                    && !AppLifecycleService.reason.length
                                                    && AppLifecycleService.eligibleCount > 0
                                                label: canClean ? "Clean idle (" + AppLifecycleService.eligibleCount + ")" : "Rescan"
                                                available: !AppLifecycleService.busy
                                                onActivated: AppLifecycleService.scan(canClean)
                                            }
                                        }
                                        Repeater {
                                            model: AppLifecycleService.residentApps
                                            delegate: SettingsRow {
                                                required property var modelData
                                                title: modelData.name
                                                detail: modelData.rssMb + " MB · "
                                                    + (modelData.activity || ("Idle for "
                                                        + root.residentAgeLabel(modelData.residentSeconds)))
                                                TextButton {
                                                    compact: true
                                                    text: "Close"
                                                    accessibleName: "Close " + modelData.name
                                                    busy: AppLifecycleService.busy
                                                    onClicked: AppLifecycleService.terminate(
                                                        modelData.group)
                                                }
                                            }
                                        }
                                    }

                                    InfoStrip {
                                        visible: AppLifecycleService.errorMessage.length > 0
                                            || !AppLifecycleService.windowsAvailable
                                        Layout.fillWidth: true
                                        error: AppLifecycleService.errorMessage.length > 0
                                        glyph: Icons.info
                                        message: AppLifecycleService.errorMessage.length > 0
                                            ? AppLifecycleService.errorMessage
                                            : AppLifecycleService.reason
                                    }
                                }
                            }
                        }

                        // Kept while a scale preview is pending, so the banner above can
                        // confirm or revert it from any section.
                        Loader {
                            id: displaysLoader
                            active: false
                            visible: root.section === "displays"
                            Layout.fillWidth: true

                            Binding {
                                target: displaysLoader
                                property: "active"
                                // Its controller registers and unregisters as the loader changes.
                                delayed: true
                                value: root.section === "displays"
                                    || !!(root.displayController?.previewing || root.displayController?.inFlight)
                            }
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    DisplayOverview {
                                        id: displayOverview
                                        Layout.fillWidth: true
                                        active: root.section === "displays" && root.visible
                                        previewing: displayControl.previewing
                                        controllerBusy: displayControl.inFlight
                                        onPlacementRequested: (name, anchor, side, alignment) =>
                                            displayControl.run("preview-place", [name, anchor, side, alignment])
                                    }

                                    DisplaySpecialControl {
                                        id: specialDisplays
                                        Layout.fillWidth: true
                                        active: root.section === "displays" && root.visible
                                        display: displayOverview.selected
                                        displays: displayOverview.displays
                                        previewing: displayControl.previewing
                                        controllerBusy: displayControl.inFlight
                                        onPreviewRequested: (action, args) => displayControl.run(action, args)
                                    }

                                    DisplayScaleControl {
                                        id: displayControl
                                        Component.onCompleted: root.displayController = displayControl
                                        Component.onDestruction: {
                                            if (root.displayController === displayControl)
                                                root.displayController = null
                                        }
                                        Layout.fillWidth: true
                                        active: root.visible && (root.section === "displays" || previewing)
                                        display: displayOverview.selected
                                        displays: displayOverview.displays
                                        snapshotValid: displayOverview.errorMessage.length === 0
                                        showAdvanced: root.advancedOpen
                                        onDisplayRefreshRequested: { displayOverview.refresh(); specialDisplays.refresh() }
                                    }

                                    GroupLabel { text: "Night light" }
                                    SettingsGroup {
                                        ChoiceRow {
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
                                        StepRow {
                                            title: "Warmth"
                                            detail: "Lower is warmer"
                                            value: Config.nightLight.temperature
                                            from: 2500; to: 5500; stepSize: 100; suffix: "K"
                                            onAdjusted: value => NightLightService.setTemperature(value)
                                        }
                                    }

                                    SettingsGroup {
                                        visible: HyprlandService.connectedMonitors.length > 1
                                        ChoiceRow {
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

                                    SettingsAdvanced {
                                        open: root.advancedOpen
                                        onToggled: root.advancedOpen = !root.advancedOpen
                                        summary: "Exact position, automatic restore, saved layouts"

                                        DisplayAutoControl {
                                            Layout.fillWidth: true
                                            active: root.section === "displays" && root.visible
                                            busy: displayControl.previewing || displayControl.inFlight
                                        }

                                        DisplayProfileControl {
                                            Layout.fillWidth: true
                                            active: root.section === "displays" && root.visible
                                            display: displayOverview.selected
                                            snapshotValid: displayOverview.errorMessage.length === 0
                                            previewing: displayControl.previewing
                                            controllerBusy: displayControl.inFlight
                                            onPreviewRequested: name => displayControl.run("preview-profile", [name])
                                        }

                                        ResetRow { onReset: HyprlandService.resetDisplayPreferences() }
                                    }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "notifications"
                            visible: root.section === "notifications"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Do not disturb"
                                            detail: "Silence alerts, keep history"
                                            checked: NotificationService.doNotDisturb
                                            onToggled: enabled => NotificationService.setDoNotDisturb(enabled)
                                        }
                                        ToggleRow {
                                            title: "Notification banners"
                                            detail: "Standard notifications appear in the Island"
                                            checked: Config.notifications.showPopups
                                            onToggled: enabled => NotificationService.setShowPopups(enabled)
                                        }
                                        ToggleRow {
                                            title: "Allow critical alerts"
                                            checked: Config.notifications.allowCriticalAlerts
                                            onToggled: enabled => NotificationService.setAllowCriticalAlerts(enabled)
                                        }
                                    }

                                    SettingsAdvanced {
                                        open: root.advancedOpen
                                        onToggled: root.advancedOpen = !root.advancedOpen
                                        summary: "Banner timing, history size"
                                        SettingsGroup {
                                            StepRow {
                                                divider: false
                                                title: "Standard banner time"
                                                value: Config.notifications.timeout / 1000
                                                from: 2; to: 10; suffix: "sec"
                                                onAdjusted: value => NotificationService.setDuration("timeout", value * 1000)
                                            }
                                            StepRow {
                                                title: "Critical banner time"
                                                value: Config.notifications.criticalTimeout / 1000
                                                from: 4; to: 15; suffix: "sec"
                                                onAdjusted: value => NotificationService.setDuration("criticalTimeout", value * 1000)
                                            }
                                            StepRow {
                                                title: "History size"
                                                detail: "Recent items, stored locally"
                                                value: Config.notifications.historyLimit
                                                from: 20; to: 100
                                                onAdjusted: value => NotificationService.setHistoryLimit(value)
                                            }
                                        }
                                        ResetRow { onReset: NotificationService.resetPreferences() }
                                    }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "sounds"
                            visible: root.section === "sounds"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Event sounds"
                                            detail: Config.sounds.enabled
                                                ? "Soft tones for the events below"
                                                : "Off · everything stays silent"
                                            checked: Config.sounds.enabled
                                            onToggled: enabled => {
                                                SettingsStore.setSoundToggle("enabled", enabled)
                                                if (enabled)
                                                    SoundService.preview("notification")
                                            }
                                        }
                                        SliderRow {
                                            title: "Sound level"
                                            detail: "On top of the output volume; muting the output silences them"
                                            from: 0.1
                                            to: 1
                                            stepSize: 0.05
                                            displayScale: 100
                                            suffix: "%"
                                            applyOnRelease: true
                                            available: Config.sounds.enabled
                                            value: Config.sounds.volume
                                            onAdjusted: value => {
                                                SettingsStore.setSoundVolume(value)
                                                SoundService.preview("notification")
                                            }
                                        }
                                    }

                                    SettingsGroup {
                                        Repeater {
                                            model: [
                                                { key: "notifications", sample: "notification", title: "Notifications", detail: "A light tick; silent in Do not disturb" },
                                                { key: "critical", sample: "critical", title: "Critical alerts", detail: "A distinct tone that always plays" },
                                                { key: "capture", sample: "shutter", title: "Screenshots and recording", detail: "Shutter, recording start and stop" },
                                                { key: "charger", sample: "charger-in", title: "Charger", detail: "Plugged in and unplugged" },
                                                { key: "battery", sample: "battery-low", title: "Battery warnings", detail: "Low and very low, even in Do not disturb" },
                                                { key: "volumeKeys", sample: "volume", title: "Volume changes", detail: "One tick at the new level" },
                                                { key: "lock", sample: "unlock", title: "Lock and unlock", detail: "A soft close and open" },
                                                { key: "login", sample: "login", title: "Login", detail: "A short chime when the session starts" },
                                                { key: "devices", sample: "device-in", title: "Devices", detail: "USB and Bluetooth connected or removed" },
                                                { key: "errors", sample: "error", title: "Failures", detail: "A low tone when a capture fails" }
                                            ]
                                            delegate: ToggleRow {
                                                required property var modelData
                                                required property int index
                                                divider: index > 0
                                                available: Config.sounds.enabled
                                                title: modelData.title
                                                detail: modelData.detail
                                                checked: Config.sounds[modelData.key] === true
                                                onToggled: enabled => {
                                                    SettingsStore.setSoundToggle(modelData.key, enabled)
                                                    if (enabled)
                                                        SoundService.preview(modelData.sample)
                                                }
                                            }
                                        }
                                    }

                                    ResetRow { onReset: SettingsStore.resetSounds() }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "media"
                            visible: root.section === "media"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Track-change presentation"
                                            detail: "Show new playback briefly"
                                            checked: Config.media.enabled
                                            onToggled: enabled => MediaService.setPresentationsEnabled(enabled)
                                        }
                                        ChoiceRow {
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

                                    SettingsAdvanced {
                                        open: root.advancedOpen
                                        onToggled: root.advancedOpen = !root.advancedOpen
                                        summary: "Presentation time, player priority"
                                        SettingsGroup {
                                            StepRow {
                                                divider: false
                                                title: "Presentation time"
                                                detail: "How long a track change stays visible"
                                                value: Config.media.presentationTimeout / 1000
                                                from: 2; to: 10; suffix: "sec"
                                                onAdjusted: value => MediaService.setPresentationTimeout(value * 1000)
                                            }
                                            ChoiceRow {
                                                title: "Player priority"
                                                detail: "Initial player"
                                                options: [{ id: "keep", label: "Keep selected" }, { id: "playing", label: "Prefer playing" }]
                                                current: Config.media.preferPlaying ? "playing" : "keep"
                                                onChosen: id => MediaService.setPreferPlaying(id === "playing")
                                            }
                                        }
                                        ResetRow { onReset: MediaService.resetPreferences() }
                                    }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "wallpaper"
                            visible: root.section === "wallpaper"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        ChoiceRow {
                                            divider: false
                                            title: "Apply selections to"
                                            detail: Config.wallpaper.target === "all"
                                                ? "One selection updates every display"
                                                : "The display that opened Minimal"
                                            options: [{ id: "current", label: "This display" }, { id: "all", label: "All displays" }]
                                            current: Config.wallpaper.target
                                            onChosen: id => WallpaperService.setTarget(id)
                                        }
                                        SettingsRow {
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

                                    SettingsAdvanced {
                                        open: root.advancedOpen
                                        onToggled: root.advancedOpen = !root.advancedOpen
                                        summary: "Duration, login video, library"
                                        SettingsGroup {
                                            SliderRow {
                                                divider: false
                                                title: "Transition duration"
                                                from: 0.3; to: 2.5; stepSize: 0.1
                                                decimals: 1
                                                suffix: " s"
                                                value: Config.wallpaper.transitionDuration
                                                onAdjusted: value => WallpaperService.setTransitionDuration(value)
                                            }
                                            SettingsRow {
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
                                            SettingsRow {
                                                title: "Library"
                                                detail: "~/Pictures/Wallpapers"
                                            }
                                        }
                                        ResetRow { onReset: WallpaperService.resetPreferences() }
                                    }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "dashboard"
                            visible: root.section === "dashboard"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    GroupLabel { text: "Overview sections · the center keeps Media or System" }
                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Calendar, weather, and notification context"
                                            checked: Config.dashboard.showHero
                                            onToggled: enabled => SettingsStore.setDashboardSection("showHero", enabled)
                                        }
                                        ToggleRow {
                                            title: "Media card"
                                            checked: Config.dashboard.showMedia
                                            onToggled: enabled => SettingsStore.setDashboardSection("showMedia", enabled)
                                        }
                                        ToggleRow {
                                            title: "System health card"
                                            checked: Config.dashboard.showSystem
                                            onToggled: enabled => SettingsStore.setDashboardSection("showSystem", enabled)
                                        }
                                        ToggleRow {
                                            title: "Quick status strip"
                                            checked: Config.dashboard.showQuickStrip
                                            onToggled: enabled => SettingsStore.setDashboardSection("showQuickStrip", enabled)
                                        }
                                    }

                                    GroupLabel { text: "Weather" }
                                    SettingsGroup {
                                        SettingsRow {
                                            divider: false
                                            title: "Location"
                                            // Type a city name and save — Open-Meteo's geocoder resolves it.
                                            detail: WeatherService.geocoding
                                                ? "Finding '" + root.weatherNameDraft + "'…"
                                                : WeatherService.errorMessage.length > 0
                                                    ? WeatherService.errorMessage
                                                    : WeatherService.configured
                                                        ? "Saved: " + Config.weather.locationName
                                                        : "Type a city name — coordinates are found automatically"
                                            detailColor: WeatherService.errorMessage.length > 0 ? Theme.error : Theme.surfaceVariantText
                                            stacked: true
                                            WeatherField {
                                                Layout.fillWidth: true
                                                label: "City name"
                                                value: root.weatherNameDraft
                                                onEdited: value => root.weatherNameDraft = value
                                                Keys.onReturnPressed: if (root.weatherDraftValid) root.saveWeatherLocation()
                                                Keys.onEnterPressed: if (root.weatherDraftValid) root.saveWeatherLocation()
                                            }
                                            TextButton {
                                                compact: true
                                                text: WeatherService.geocoding ? "Saving…" : "Save"
                                                enabled: root.weatherDraftValid
                                                onClicked: root.saveWeatherLocation()
                                            }
                                            TextButton {
                                                compact: true
                                                text: "Clear"
                                                enabled: WeatherService.configured && !WeatherService.geocoding
                                                onClicked: {
                                                    SettingsStore.clearWeatherLocation()
                                                    root.weatherNameDraft = ""
                                                }
                                            }
                                        }
                                    }

                                    ResetRow { onReset: SettingsStore.resetDashboard() }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "shortcuts"
                            visible: root.section === "shortcuts"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Manage Minimal shortcuts"
                                            detail: ShortcutService.errorMessage.length > 0
                                                ? ShortcutService.errorMessage
                                                : ShortcutService.installed
                                                    ? ShortcutService.statusLabel + " · reversible"
                                                    : ShortcutService.statusLabel
                                            detailColor: ShortcutService.errorMessage.length > 0 ? Theme.error : Theme.surfaceVariantText
                                            checked: ShortcutService.installed
                                            toggleAvailable: !ShortcutService.busy
                                            onToggled: enabled => ShortcutService.setManaged(enabled)
                                        }
                                    }

                                    GroupLabel {
                                        visible: ShortcutService.installed
                                        text: "Minimal actions · turned-off actions still work in the shell"
                                    }
                                    SettingsGroup {
                                        visible: ShortcutService.installed && ShortcutService.entries.length > 0
                                        Repeater {
                                            model: ShortcutService.entries
                                            delegate: ToggleRow {
                                                required property var modelData
                                                required property int index
                                                divider: index > 0
                                                title: modelData.label
                                                detail: modelData.keys
                                                checked: ShortcutService.enabled(modelData.id)
                                                toggleAvailable: !ShortcutService.busy && ShortcutService.installed
                                                onToggled: enabled => ShortcutService.setEnabled(modelData.id, enabled)
                                            }
                                        }
                                    }

                                    ResetRow {
                                        available: !ShortcutService.busy
                                        onReset: ShortcutService.resetPreferences()
                                    }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "island" && root.islandEditor === "overview"
                            visible: root.section === "island" && root.islandEditor === "overview"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        SettingsLinkRow {
                                            divider: false
                                            title: "Size"
                                            detail: "Resting "
                                                + Math.round((Config.island.dormantWidth - 150) / 170 * 100) + "% · hover "
                                                + Math.round((Config.island.hoverWidth - 470) / 290 * 100) + "% · expanded "
                                                + Math.round((Config.island.expandedWidth - 620) / 280 * 100) + "%"
                                            actionText: "Live edit"
                                            onActivated: {
                                                root.pillPreviewMode = "rest"
                                                root.islandEditor = "geometry"
                                                settingsScroll.contentY = 0
                                            }
                                        }
                                        SettingsLinkRow {
                                            title: "Content"
                                            detail: "Resting slot, hover items, and sizes"
                                            actionText: "Customize"
                                            onActivated: {
                                                root.pillPreviewMode = "rest"
                                                root.islandEditor = "content"
                                                settingsScroll.contentY = 0
                                            }
                                        }
                                        SettingsLinkRow {
                                            title: "Placement"
                                            detail: "Gap and workspace clearance"
                                            actionText: "Edit"
                                            onActivated: root.islandEditor = "placement"
                                        }
                                    }

                                    SettingsGroup {
                                        ChoiceRow {
                                            divider: false
                                            title: "Style"
                                            detail: Config.appearance.islandAttached
                                                ? "Connected to the top edge"
                                                : "Detached, using the top gap"
                                            options: [{ id: "floating", label: "Floating" }, { id: "attached", label: "Attached" }]
                                            current: Config.appearance.islandStyle
                                            onChosen: id => AppearanceService.setIslandStyle(id)
                                        }
                                        ChoiceRow {
                                            title: "Clock"
                                            detail: "Resting, hover, and clock views"
                                            options: [{ id: "12", label: "12 hour" }, { id: "24", label: "24 hour" }]
                                            current: Config.appearance.use24HourClock ? "24" : "12"
                                            onChosen: id => SettingsStore.setClock24Hour(id === "24")
                                        }
                                        ToggleRow {
                                            title: "Reduce motion"
                                            detail: "Fewer morphs and fades"
                                            checked: Config.appearance.reducedMotion
                                            onToggled: enabled => AppearanceService.setReducedMotion(enabled)
                                        }
                                    }

                                    SettingsAdvanced {
                                        open: root.advancedOpen
                                        onToggled: root.advancedOpen = !root.advancedOpen
                                        summary: "Border, auto hide, density, corners, animation"
                                        SettingsGroup {
                                            ToggleRow {
                                                divider: false
                                                title: "Border"
                                                detail: Config.island.borderEnabled
                                                    ? "Uses the active theme outline"
                                                    : "Hidden · thickness is kept"
                                                checked: Config.island.borderEnabled
                                                onToggled: enabled => AppearanceService.setIslandBorderEnabled(enabled)
                                            }
                                            SliderRow {
                                                visible: Config.island.borderEnabled
                                                title: "Border thickness"
                                                from: 1; to: 4
                                                suffix: " px"
                                                value: Config.island.borderThickness
                                                onAdjusted: value => AppearanceService.setIslandMetric("borderThickness", value)
                                            }
                                        }
                                        SettingsGroup {
                                            ToggleRow {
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
                                            ToggleRow {
                                                visible: Config.island.autoHide
                                                title: "Reveal lip"
                                                checked: Config.island.showRevealLip
                                                onToggled: enabled => SettingsStore.setIslandRevealLip(enabled)
                                            }
                                            StepRow {
                                                visible: Config.island.autoHide
                                                title: "Hide after"
                                                value: Config.island.autoHideDelay / 1000
                                                from: 1; to: 10; suffix: "sec"
                                                onAdjusted: value => SettingsStore.setIslandMetric("autoHideDelay", value * 1000)
                                            }
                                        }
                                        SettingsGroup {
                                            ChoiceRow {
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
                                            ChoiceRow {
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
                                            ChoiceRow {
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
                                        ResetRow { onReset: AppearanceService.resetIslandAndMotion() }
                                    }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "island" && root.islandEditor === "geometry"
                            visible: root.section === "island" && root.islandEditor === "geometry"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    RowLayout {
                                        Layout.fillWidth: true
                                        TextButton {
                                            text: "‹ Back"
                                            onClicked: root.islandEditor = "overview"
                                        }
                                        Item { Layout.fillWidth: true }
                                        SettingsChoice {
                                            Layout.preferredWidth: 78
                                            label: "Resting"
                                            selected: root.pillPreviewMode === "rest"
                                            onActivated: root.pillPreviewMode = "rest"
                                        }
                                        SettingsChoice {
                                            Layout.preferredWidth: 78
                                            label: "Hover"
                                            selected: root.pillPreviewMode === "hover"
                                            onActivated: root.pillPreviewMode = "hover"
                                        }
                                        SettingsChoice {
                                            Layout.preferredWidth: 78
                                            label: "Expanded"
                                            selected: root.pillPreviewMode === "expanded"
                                            onActivated: root.pillPreviewMode = "expanded"
                                        }
                                    }

                                    SettingsCard {
                                        Layout.fillWidth: true
                                        title: root.pillPreviewMode === "rest"
                                            ? "Resting size" : root.pillPreviewMode === "hover"
                                                ? "Hover size" : "Expanded size"
                                        detail: root.pillPreviewMode === "expanded"
                                            ? "Width and layout scale for every expanded page"
                                            : "Width and height for this Island state"
                                        contentHeight: 52
                                        ColumnLayout {
                                            anchors.fill: parent
                                            spacing: Theme.space2
                                            MetricRow {
                                                visible: root.pillPreviewMode === "rest"
                                                Layout.fillWidth: true
                                                label: "Resting width"
                                                value: Config.island.dormantWidth
                                                from: 150; to: 320
                                                displayPercent: true
                                                onAdjusted: value => AppearanceService
                                                    .setIslandMetric("dormantWidth", value)
                                            }
                                            MetricRow {
                                                visible: root.pillPreviewMode === "hover"
                                                Layout.fillWidth: true
                                                label: "Hover width"
                                                value: Config.island.hoverWidth
                                                from: 470; to: 760
                                                displayPercent: true
                                                onAdjusted: value => AppearanceService
                                                    .setIslandMetric("hoverWidth", value)
                                            }
                                            MetricRow {
                                                visible: root.pillPreviewMode === "expanded"
                                                Layout.fillWidth: true
                                                label: "Expanded width"
                                                value: Config.island.expandedWidth
                                                from: 620; to: 900
                                                displayPercent: true
                                                applyOnRelease: true
                                                onAdjusted: value => AppearanceService
                                                    .setIslandMetric("expandedWidth", value)
                                            }
                                            MetricRow {
                                                visible: root.pillPreviewMode === "expanded"
                                                Layout.fillWidth: true
                                                label: "Expanded scale"
                                                value: Config.island.expandedScale * 100
                                                from: 80; to: 120; suffix: "%"
                                                applyOnRelease: true
                                                onAdjusted: value => AppearanceService
                                                    .setIslandMetric("expandedScale", value)
                                            }
                                            MetricRow {
                                                visible: root.pillPreviewMode === "rest"
                                                Layout.fillWidth: true
                                                label: "Resting height"
                                                value: Config.island.restHeightIncrease
                                                from: 0; to: 32
                                                displayPercent: true
                                                onAdjusted: value => AppearanceService
                                                    .setIslandMetric("restHeightIncrease", value)
                                            }
                                            MetricRow {
                                                visible: root.pillPreviewMode === "hover"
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
                            }
                        }

                        Loader {
                            active: root.section === "island" && root.islandEditor === "placement"
                            visible: root.section === "island" && root.islandEditor === "placement"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    TextButton {
                                        text: "‹ Back"
                                        onClicked: root.islandEditor = "overview"
                                    }

                                    SettingsCard {
                                        Layout.fillWidth: true
                                        title: "Screen placement"
                                        detail: "Placement and workspace gap"
                                        contentHeight: 52
                                        ColumnLayout {
                                            anchors.fill: parent
                                            spacing: Theme.space2
                                            MetricRow {
                                                Layout.fillWidth: true
                                                label: "Top gap"
                                                value: Config.island.topMargin
                                                from: 0; to: 16
                                                available: !Config.appearance.islandAttached
                                                onAdjusted: value => AppearanceService
                                                    .setIslandMetric("topMargin", value)
                                            }
                                            MetricRow {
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
                            }
                        }

                        Loader {
                            active: root.section === "island" && root.islandEditor === "content"
                            visible: root.section === "island" && root.islandEditor === "content"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    RowLayout {
                                        Layout.fillWidth: true
                                        TextButton {
                                            text: "‹ Back"
                                            onClicked: root.islandEditor = "overview"
                                        }
                                        Item { Layout.fillWidth: true }
                                        SettingsChoice {
                                            Layout.preferredWidth: 84
                                            label: "Resting"
                                            selected: root.pillPreviewMode === "rest"
                                            onActivated: root.pillPreviewMode = "rest"
                                        }
                                        SettingsChoice {
                                            Layout.preferredWidth: 84
                                            label: "Hover"
                                            selected: root.pillPreviewMode === "hover"
                                            onActivated: root.pillPreviewMode = "hover"
                                        }
                                        SettingsChoice {
                                            Layout.preferredWidth: 84
                                            label: "Expanded"
                                            selected: root.pillPreviewMode === "expanded"
                                            onActivated: root.pillPreviewMode = "expanded"
                                        }
                                    }

                                    // The resting Island chooses its own slot, so there is
                                    // nothing to arrange; explain what it will show instead.
                                    SettingsCard {
                                        visible: root.pillPreviewMode === "rest"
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

                                    SettingsCard {
                                        visible: root.pillPreviewMode === "hover"
                                        Layout.fillWidth: true
                                        title: "Hover Island items"
                                        detail: "Drag items into slots, between slots, or into remove"
                                        contentHeight: 224
                                        IslandOrderEditor {
                                            anchors.fill: parent
                                            context: "hover"
                                        }
                                    }

                                    SettingsCard {
                                        Layout.fillWidth: true
                                        title: root.pillPreviewMode === "rest"
                                            ? "Resting spacing & scale"
                                            : root.pillPreviewMode === "hover"
                                                ? "Hover spacing & scale"
                                                : "Expanded font & top icons"
                                        detail: root.pillPreviewMode === "rest"
                                            ? "Tune resting spacing, text, and icon scale"
                                            : root.pillPreviewMode === "hover"
                                                ? "Adjust item gaps and outer padding independently"
                                                : "Size text and top navigation icons independently of layout scale"
                                        contentHeight: root.pillPreviewMode === "rest"
                                            ? 110 : root.pillPreviewMode === "hover" ? 140 : 84
                                        ColumnLayout {
                                            anchors.fill: parent
                                            spacing: Theme.space2
                                            MetricRow {
                                                visible: root.pillPreviewMode !== "expanded"
                                                Layout.fillWidth: true
                                                label: "Item spacing"
                                                value: root.pillPreviewMode === "rest"
                                                    ? Config.island.restItemSpacing
                                                    : Config.island.hoverItemSpacing
                                                from: 2
                                                to: root.pillPreviewMode === "rest" ? 18 : 20
                                                onAdjusted: value => root.setIslandSpacing(
                                                    root.pillPreviewMode, value)
                                            }
                                            MetricRow {
                                                visible: root.pillPreviewMode === "hover"
                                                Layout.fillWidth: true
                                                label: "Outer edge padding"
                                                value: Config.island.hoverEdgePadding
                                                from: 8; to: 48
                                                onAdjusted: value => SettingsStore
                                                    .setIslandMetric("hoverEdgePadding", value)
                                            }
                                            PreferenceToggleRow {
                                                visible: root.pillPreviewMode !== "expanded"
                                                Layout.fillWidth: true
                                                label: "Sync font and icons"
                                                checked: root.pillPreviewMode === "rest"
                                                    ? Config.island.restScaleSynced
                                                    : Config.island.hoverScaleSynced
                                                onToggled: enabled => SettingsStore
                                                    .setIslandContentSync(
                                                        root.pillPreviewMode, enabled)
                                            }
                                            MetricRow {
                                                Layout.fillWidth: true
                                                // Synced: one slider drives both, so show one.
                                                label: root.contentScaleSynced
                                                    ? "Text and icon size" : "Font size"
                                                value: (root.pillPreviewMode === "rest"
                                                    ? Config.island.restTextScale
                                                    : root.pillPreviewMode === "hover"
                                                        ? Config.island.hoverTextScale
                                                        : Config.island.expandedTextScale) * 100
                                                from: 80; to: 130; suffix: "%"
                                                onAdjusted: value => SettingsStore
                                                    .setIslandContentScale(
                                                        root.pillPreviewMode, "text", value)
                                            }
                                            MetricRow {
                                                visible: !root.contentScaleSynced
                                                Layout.fillWidth: true
                                                label: root.pillPreviewMode === "expanded"
                                                    ? "Top icon size" : "Icon size"
                                                value: (root.pillPreviewMode === "rest"
                                                    ? Config.island.restIconScale
                                                    : root.pillPreviewMode === "hover"
                                                        ? Config.island.hoverIconScale
                                                        : Config.island.expandedIconScale) * 100
                                                from: 80; to: 130; suffix: "%"
                                                onAdjusted: value => SettingsStore
                                                    .setIslandContentScale(
                                                        root.pillPreviewMode, "icon", value)
                                            }
                                            PreferenceToggleRow {
                                                visible: root.pillPreviewMode === "expanded"
                                                Layout.fillWidth: true
                                                label: "Show borders on cards and controls"
                                                checked: Config.island.expandedItemBordersEnabled
                                                onToggled: enabled => SettingsStore
                                                    .setExpandedItemBordersEnabled(enabled)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Loader {
                            active: root.section === "integrations"
                            visible: root.section === "integrations"
                            Layout.fillWidth: true
                            sourceComponent: Component {
                                ColumnLayout {
                                    spacing: Theme.space2

                                    SettingsGroup {
                                        ToggleRow {
                                            divider: false
                                            title: "Minimal shell"
                                            detail: "Wallpaper-derived semantic colors"
                                            checked: Config.appearance.wallpaperPaletteEnabled
                                            onToggled: enabled => AppearanceService.setMinimalPaletteEnabled(enabled)
                                        }
                                        ToggleRow {
                                            title: "Hyprlock"
                                            detail: "Minimal palette, wallpaper, and lock layout"
                                            checked: Config.externalThemes.hyprlockEnabled
                                            toggleAvailable: !AppearanceService.changingIntegration
                                            onToggled: enabled => AppearanceService.setHyprlockEnabled(enabled)
                                        }
                                        ToggleRow {
                                            title: "Terminal tools"
                                            detail: "Kitty, Starship, and Fastfetch palettes"
                                            checked: AppearanceService.terminalThemesEnabled
                                            toggleAvailable: AppearanceService.terminalThemesReady
                                                && !AppearanceService.changingIntegration
                                            onToggled: enabled => AppearanceService.setTerminalThemesEnabled(enabled)
                                        }
                                    }

                                    GroupLabel { text: "Manual · Minimal leaves these untouched" }
                                    SettingsGroup {
                                        Repeater {
                                            model: [
                                                { name: "Hyprland", detail: "Window borders and compositor colors" },
                                                { name: "GTK / Thunar", detail: "Application toolkit theme" },
                                                { name: "Qt", detail: "Qt application color scheme" }
                                            ]
                                            delegate: SettingsRow {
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

                                    InfoStrip {
                                        Layout.fillWidth: true
                                        glyph: Icons.info
                                        message: "Managed targets are reversible."
                                    }
                                }
                            }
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
        default property alias content: advancedBody.data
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

        ColumnLayout {
            id: advancedBody
            visible: advanced.open
            Layout.fillWidth: true
            spacing: Theme.space2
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
