import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../panels"
import "../services"

Item {
    id: root

    property var monitor
    property string page: "overview"
    property bool active: false
    // Retain visited pages briefly across a collapse, then release them. This
    // makes accidental closes and quick reopens cheap without pinning them all day.
    property var warmPages: ({})
    function markWarm(id: string): void {
        if (warmPages[id]) return
        const next = Object.assign({}, warmPages)
        next[id] = true
        warmPages = next
    }
    function warmSlot(which: string): string {
        return which === "weather" || which === "calendar"
            || which === "media-center" || which === "system"
            || which === "battery" ? "insight" : which
    }
    function isWarm(id: string): bool { return warmPages[id] === true }
    onPageChanged: if (active) markWarm(warmSlot(page))
    onActiveChanged: {
        if (active) {
            evictionTimer.stop()
            markWarm(warmSlot(page))
        } else {
            evictionTimer.restart()
        }
        updateMetricsConsumer()
    }
    Timer {
        id: evictionTimer
        interval: 60000
        onTriggered: {
            // Settings is the heaviest page and the one users expect to open
            // instantly. Keep it resident; rebuilding it cold is the only
            // delay that is actually noticeable. Other pages still release.
            root.warmPages = root.warmPages.settings ? { settings: true } : ({})
        }
    }
    // Stored on the root (not aliased) so Island can write it even while
    // the settings page is unloaded; the page binds to it on creation.
    // Default to Appearance: the gear opens this page directly, and an empty
    // section id fell through to the "unknown section" header, which rendered
    // a titled but completely blank panel.
    property string settingsSection: "appearance"
    readonly property bool overviewOpen: page === "overview"
    readonly property bool notificationsOpen: page === "notifications"
    readonly property bool captureOpen: page === "capture"
    readonly property bool sessionOpen: page === "session"
    readonly property bool settingsOpen: page === "settings"
    readonly property bool settingsLivePreviewActive: active && settingsOpen
        && (settingsLoader.item ? settingsLoader.item.livePreviewActive : false)
    readonly property string settingsPreviewMode:
        settingsLoader.item ? settingsLoader.item.pillPreviewMode : ""
    readonly property bool controlCenterOpen: page === "control-center"
    readonly property bool insightOpen: page === "weather" || page === "calendar"
        || page === "media-center" || page === "system" || page === "battery"
    readonly property bool controlCenterDetailOpen:
        controlCenterOpen && controlCenterLoader.item
            && controlCenterLoader.item.detailOpen
    readonly property real controlCenterDetailProgress:
        (controlCenterOpen && controlCenterLoader.item)
            ? controlCenterLoader.item.detailProgress : 0
    readonly property bool controlCenterDetailTransitionActive:
        (controlCenterOpen && controlCenterLoader.item)
            && controlCenterLoader.item.detailTransitionActive
    signal pageSelected(string selectedPage)
    signal dismissRequested(bool forceDormant)

    // More than one monitor can host an Island. Register each instance instead
    // of letting the last-created one overwrite a singleton binding.
    function updateMetricsConsumer(): void {
        SystemService.setConsumerVisible(root,
            root.active && (root.overviewOpen || root.insightOpen))
    }
    onOverviewOpenChanged: updateMetricsConsumer()
    onInsightOpenChanged: updateMetricsConsumer()
    Component.onCompleted: {
        if (root.active) root.markWarm(root.warmSlot(root.page))
        // Build Settings while the shell is starting so the gear never shows
        // the async Loader's "Loading…" placeholder on first open.
        root.markWarm("settings")
        updateMetricsConsumer()
    }
    Component.onDestruction: SystemService.setConsumerVisible(root, false)

    function closeTransientUi(): bool {
        const session = sessionLoader.item
        if (sessionOpen && session && session.cancelConfirmation())
            return true
        const control = controlCenterLoader.item
        if (controlCenterOpen && control && control.closeExpandedSection())
            return true
        return false
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: Theme.space3

        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 34

            RowLayout {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.space2
                Rectangle {
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Session"
                    Accessible.description: "Open session"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    Keys.onReturnPressed: root.pageSelected(root.sessionOpen ? "overview" : "session")
                    Keys.onEnterPressed: root.pageSelected(root.sessionOpen ? "overview" : "session")
                    Keys.onSpacePressed: root.pageSelected(root.sessionOpen ? "overview" : "session")
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: root.sessionOpen ? Theme.primaryContainer
                        : sessionNavHover.hovered
                            ? Theme.surfaceContainerHigh : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰐥"
                        color: root.sessionOpen
                            ? Theme.primaryContainerText : Theme.surfaceVariantText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Config.island.expandedTopIconPixelSize(Theme.iconSmall)
                        scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                            Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
                    }

                    HoverHandler { id: sessionNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.sessionOpen
                            ? "overview" : "session")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Capture"
                    Accessible.description: "Open capture"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    Keys.onReturnPressed: root.pageSelected(root.captureOpen ? "overview" : "capture")
                    Keys.onEnterPressed: root.pageSelected(root.captureOpen ? "overview" : "capture")
                    Keys.onSpacePressed: root.pageSelected(root.captureOpen ? "overview" : "capture")
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: root.captureOpen ? Theme.primaryContainer
                        : captureNavHover.hovered
                            ? Theme.surfaceContainerHigh : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: CaptureService.recording ? "󰑊" : "󰄀"
                        color: CaptureService.recording ? Theme.error
                            : root.captureOpen ? Theme.primaryContainerText
                            : Theme.surfaceVariantText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Config.island.expandedTopIconPixelSize(Theme.iconSmall)
                        scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                            Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
                    }

                    HoverHandler { id: captureNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.captureOpen
                            ? "overview" : "capture")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Notifications"
                    Accessible.description: "Open notifications"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    Keys.onReturnPressed: root.pageSelected(root.notificationsOpen ? "overview" : "notifications")
                    Keys.onEnterPressed: root.pageSelected(root.notificationsOpen ? "overview" : "notifications")
                    Keys.onSpacePressed: root.pageSelected(root.notificationsOpen ? "overview" : "notifications")
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: root.notificationsOpen ? Theme.primaryContainer
                        : notificationsNavHover.hovered
                            ? Theme.surfaceContainerHigh : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: NotificationService.unread > 0 ? "󰂚" : "󰂜"
                        color: NotificationService.unread > 0 ? Theme.primary
                            : root.notificationsOpen ? Theme.primaryContainerText
                            : Theme.surfaceVariantText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Config.island.expandedTopIconPixelSize(Theme.iconSmall)
                        scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                            Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
                    }

                    HoverHandler { id: notificationsNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.notificationsOpen
                            ? "overview" : "notifications")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Controls"
                    Accessible.description: "Open controls"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    Keys.onReturnPressed: root.pageSelected(root.controlCenterOpen ? "overview" : "control-center")
                    Keys.onEnterPressed: root.pageSelected(root.controlCenterOpen ? "overview" : "control-center")
                    Keys.onSpacePressed: root.pageSelected(root.controlCenterOpen ? "overview" : "control-center")
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: root.controlCenterOpen ? Theme.primaryContainer
                        : controlsNavHover.hovered
                            ? Theme.surfaceContainerHigh : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰘮"
                        color: root.controlCenterOpen
                            ? Theme.primaryContainerText : Theme.surfaceVariantText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Config.island.expandedTopIconPixelSize(Theme.iconSmall)
                        scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                            Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
                    }

                    HoverHandler { id: controlsNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.controlCenterOpen
                            ? "overview" : "control-center")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Overview"
                    Accessible.description: "Open overview"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    Keys.onReturnPressed: root.pageSelected("overview")
                    Keys.onEnterPressed: root.pageSelected("overview")
                    Keys.onSpacePressed: root.pageSelected("overview")
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: root.overviewOpen ? Theme.primaryContainer
                        : overviewNavHover.hovered
                            ? Theme.surfaceContainerHigh : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰕮"
                        color: root.overviewOpen
                            ? Theme.primaryContainerText : Theme.surfaceVariantText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Config.island.expandedTopIconPixelSize(Theme.iconSmall)
                        scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                            Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
                    }

                    HoverHandler { id: overviewNavHover }
                    TapHandler {
                        onTapped: root.pageSelected("overview")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Insights"
                    Accessible.description: "Open insights"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    Keys.onReturnPressed: root.pageSelected(root.insightOpen ? "overview" : "weather")
                    Keys.onEnterPressed: root.pageSelected(root.insightOpen ? "overview" : "weather")
                    Keys.onSpacePressed: root.pageSelected(root.insightOpen ? "overview" : "weather")
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: root.insightOpen ? Theme.primaryContainer
                        : insightsNavHover.hovered
                            ? Theme.surfaceContainerHigh : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰄨"
                        color: root.insightOpen
                            ? Theme.primaryContainerText : Theme.surfaceVariantText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Config.island.expandedTopIconPixelSize(Theme.iconSmall)
                        scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                            Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
                    }

                    HoverHandler { id: insightsNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.insightOpen ? "overview" : "weather")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Settings"
                    Accessible.description: "Open settings"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    Keys.onReturnPressed: root.pageSelected(root.settingsOpen ? "overview" : "settings")
                    Keys.onEnterPressed: root.pageSelected(root.settingsOpen ? "overview" : "settings")
                    Keys.onSpacePressed: root.pageSelected(root.settingsOpen ? "overview" : "settings")
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: root.settingsOpen ? Theme.primaryContainer
                        : settingsNavHover.hovered
                            ? Theme.surfaceContainerHigh : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰒓"
                        color: root.settingsOpen
                            ? Theme.primaryContainerText : Theme.surfaceVariantText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Config.island.expandedTopIconPixelSize(Theme.iconSmall)
                        scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                            Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
                    }

                    HoverHandler { id: settingsNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.settingsOpen
                            ? "overview" : "settings")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }


            }

            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: ShellState.time
                color: Theme.primary
                font.family: Config.appearance.monoFontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
                font.weight: Font.Bold
            }
        }

        // Keep a visible status in the same layout cell until asynchronous
        // construction completes (or if a component cannot be created).
        Text {
            readonly property var currentLoader: root.notificationsOpen ? notificationsLoader
                : root.captureOpen ? captureLoader : root.sessionOpen ? sessionLoader
                : root.settingsOpen ? settingsLoader : root.overviewOpen ? overviewLoader
                : root.controlCenterOpen ? controlCenterLoader : insightLoader
            visible: root.active && (currentLoader.status === Loader.Loading
                || currentLoader.status === Loader.Error)
            Layout.fillWidth: true
            Layout.fillHeight: true
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: currentLoader.status === Loader.Error ? "Unable to load this page" : "Loading…"
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
        }

        // Pages are loaded on demand and retained briefly after closing.

        Loader {
            asynchronous: true
            id: notificationsLoader
            active: root.isWarm("notifications")
            visible: root.notificationsOpen && status === Loader.Ready
            Layout.fillWidth: true
            Layout.fillHeight: true
            // The Loader owns visibility, but the loaded page also needs its
            // own visible property to change: several pages refresh, reset
            // confirmation state or mark notifications read in
            // onVisibleChanged, which never fires if the item stays
            // "visible" while its Loader is hidden.
            onLoaded: item.visible = Qt.binding(() => root.notificationsOpen)
            sourceComponent: NotificationCenter {
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
        }

        Loader {
            asynchronous: true
            id: captureLoader
            active: root.isWarm("capture")
            visible: root.captureOpen && status === Loader.Ready
            Layout.fillWidth: true
            Layout.fillHeight: true
            // The Loader owns visibility, but the loaded page also needs its
            // own visible property to change: several pages refresh, reset
            // confirmation state or mark notifications read in
            // onVisibleChanged, which never fires if the item stays
            // "visible" while its Loader is hidden.
            onLoaded: item.visible = Qt.binding(() => root.captureOpen)
            sourceComponent: CapturePage {
                monitor: root.monitor
                Layout.fillWidth: true
                Layout.fillHeight: true
                onDismissRequested: forceDormant =>
                    root.dismissRequested(forceDormant)
            }
        }

        Loader {
            asynchronous: true
            id: sessionLoader
            active: root.isWarm("session")
            visible: root.sessionOpen && status === Loader.Ready
            Layout.fillWidth: true
            Layout.fillHeight: true
            // The Loader owns visibility, but the loaded page also needs its
            // own visible property to change: several pages refresh, reset
            // confirmation state or mark notifications read in
            // onVisibleChanged, which never fires if the item stays
            // "visible" while its Loader is hidden.
            onLoaded: item.visible = Qt.binding(() => root.sessionOpen)
            sourceComponent: SessionPage {
                Layout.fillWidth: true
                Layout.fillHeight: true
                onDismissRequested: root.dismissRequested(false)
            }
        }

        Loader {
            asynchronous: true
            id: settingsLoader
            active: root.isWarm("settings")
            visible: root.settingsOpen && status === Loader.Ready
            Layout.fillWidth: true
            Layout.fillHeight: true
            // The Loader owns visibility, but the loaded page also needs its
            // own visible property to change: several pages refresh, reset
            // confirmation state or mark notifications read in
            // onVisibleChanged, which never fires if the item stays
            // "visible" while its Loader is hidden.
            onLoaded: item.visible = Qt.binding(() => root.settingsOpen)
            sourceComponent: SettingsPage {
                section: root.settingsSection
                onSectionChanged: root.settingsSection = section
                monitor: root.monitor
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
        }

        Loader {
            asynchronous: true
            id: overviewLoader
            active: root.isWarm("overview")
            visible: root.overviewOpen && status === Loader.Ready
            Layout.fillWidth: true
            Layout.fillHeight: true
            // The Loader owns visibility, but the loaded page also needs its
            // own visible property to change: several pages refresh, reset
            // confirmation state or mark notifications read in
            // onVisibleChanged, which never fires if the item stays
            // "visible" while its Loader is hidden.
            onLoaded: item.visible = Qt.binding(() => root.overviewOpen)
            sourceComponent: Dashboard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                onPageRequested: page => root.pageSelected(page)
            }
        }

        Loader {
            asynchronous: true
            id: controlCenterLoader
            active: root.isWarm("control-center")
            visible: root.controlCenterOpen && status === Loader.Ready
            Layout.fillWidth: true
            Layout.fillHeight: true
            // The Loader owns visibility, but the loaded page also needs its
            // own visible property to change: several pages refresh, reset
            // confirmation state or mark notifications read in
            // onVisibleChanged, which never fires if the item stays
            // "visible" while its Loader is hidden.
            onLoaded: item.visible = Qt.binding(() => root.controlCenterOpen)
            sourceComponent: ControlCenter {
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
        }

        Loader {
            asynchronous: true
            id: insightLoader
            active: root.isWarm("insight")
            visible: root.insightOpen && status === Loader.Ready
            Layout.fillWidth: true
            Layout.fillHeight: true
            // The Loader owns visibility, but the loaded page also needs its
            // own visible property to change: several pages refresh, reset
            // confirmation state or mark notifications read in
            // onVisibleChanged, which never fires if the item stays
            // "visible" while its Loader is hidden.
            onLoaded: item.visible = Qt.binding(() => root.insightOpen)
            sourceComponent: InsightCenter {
                selectedPage: root.page
                Layout.fillWidth: true
                Layout.fillHeight: true
                onPageRequested: page => root.pageSelected(page)
            }
        }

    }
}
