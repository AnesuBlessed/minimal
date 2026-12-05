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

        // Three places to browse on the left; actions on the right. Insight
        // pages (weather, calendar, media, system, battery) open from Home
        // cards and keep Home selected.
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 32

            RowLayout {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                NavTab {
                    objectName: "nav-home"
                    label: "Home"
                    selected: root.overviewOpen || root.insightOpen
                    onActivated: root.pageSelected("overview")
                }
                NavTab {
                    objectName: "nav-controls"
                    label: "Controls"
                    selected: root.controlCenterOpen
                    onActivated: root.pageSelected(root.controlCenterOpen
                        ? "overview" : "control-center")
                }
                NavTab {
                    objectName: "nav-alerts"
                    label: "Alerts"
                    badge: NotificationService.unread > 0
                    selected: root.notificationsOpen
                    onActivated: root.pageSelected(root.notificationsOpen
                        ? "overview" : "notifications")
                }
            }

            RowLayout {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Text {
                    Layout.rightMargin: Theme.space2
                    text: ShellState.time
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                    font.weight: Font.Medium
                    font.features: { "tnum": 1 }
                }
                NavAction {
                    objectName: "nav-capture"
                    label: "Capture"
                    icon: CaptureService.recording ? Icons.record : Icons.camera
                    tone: CaptureService.recording ? Theme.error : Theme.surfaceVariantText
                    selected: root.captureOpen
                    onActivated: root.pageSelected(root.captureOpen ? "overview" : "capture")
                }
                NavAction {
                    objectName: "nav-settings"
                    label: "Settings"
                    icon: Icons.settings
                    selected: root.settingsOpen
                    onActivated: root.pageSelected(root.settingsOpen ? "overview" : "settings")
                }
                NavAction {
                    objectName: "nav-session"
                    label: "Power"
                    icon: Icons.power
                    selected: root.sessionOpen
                    onActivated: root.pageSelected(root.sessionOpen ? "overview" : "session")
                }
            }
        }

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

    component NavTab: Rectangle {
        id: tab
        property string label: ""
        property bool selected: false
        property bool badge: false
        signal activated()
        implicitWidth: tabLabel.implicitWidth + Theme.space3 * 2 + (badge ? 8 : 0)
        implicitHeight: 28
        radius: Theme.radiusSmall
        color: selected ? Theme.fillSelected
            : tabHover.hovered ? Theme.fillHover : "transparent"
        border.width: activeFocus ? 1 : 0
        border.color: Theme.primary
        activeFocusOnTab: true
        Accessible.role: Accessible.PageTab
        Accessible.name: label
        Accessible.description: badge ? "Unread notifications" : ""
        Keys.onReturnPressed: activated()
        Keys.onEnterPressed: activated()
        Keys.onSpacePressed: activated()

        Text {
            id: tabLabel
            anchors.verticalCenter: parent.verticalCenter
            x: Theme.space3
            text: tab.label
            color: tab.selected ? Theme.surfaceText : Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall + 1, false)
            font.weight: tab.selected ? Font.DemiBold : Font.Medium
        }
        Rectangle {
            visible: tab.badge
            anchors.left: tabLabel.right
            anchors.leftMargin: 5
            anchors.verticalCenter: tabLabel.verticalCenter
            anchors.verticalCenterOffset: -4
            width: 5
            height: 5
            radius: 2.5
            color: Theme.primary
        }
        HoverHandler { id: tabHover }
        TapHandler { onTapped: tab.activated() }
        Behavior on color { ColorAnimation { duration: Animations.fast } }
    }

    component NavAction: Rectangle {
        id: action
        property string label: ""
        property string icon: ""
        property bool selected: false
        property color tone: Theme.surfaceVariantText
        signal activated()
        implicitWidth: 30
        implicitHeight: 28
        radius: Theme.radiusSmall
        color: selected ? Theme.fillSelected
            : actionHover.hovered ? Theme.fillHover : "transparent"
        border.width: activeFocus ? 1 : 0
        border.color: Theme.primary
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: label
        Keys.onReturnPressed: activated()
        Keys.onEnterPressed: activated()
        Keys.onSpacePressed: activated()

        Text {
            anchors.centerIn: parent
            text: action.icon
            color: action.selected ? Theme.surfaceText : action.tone
            font.family: Icons.family
            font.pixelSize: Config.island.expandedTopIconPixelSize(Theme.iconSmall)
            scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
        }
        HoverHandler { id: actionHover }
        TapHandler { onTapped: action.activated() }
        Behavior on color { ColorAnimation { duration: Animations.fast } }
    }
}
