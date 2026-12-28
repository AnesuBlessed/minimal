import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

Item {
    id: root

    readonly property int navigationHeight: 32
    property var monitor
    property string page: "overview"
    property bool active: false
    property bool presentationTarget: true
    property bool contentVisible: false
    // Reduced motion reveals the page immediately, leaving no expansion
    // animation in which to build the cards.
    readonly property bool keepHome: presentationTarget && Config.appearance.reducedMotion
    property var warmPages: ({})
    onKeepHomeChanged: {
        if (keepHome) markWarm("overview")
        else if (!active) evictionTimer.restart()
    }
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
    property string retryingPage: ""
    function retryCurrentPage(): void {
        retryingPage = warmSlot(page)
        Qt.callLater(() => retryingPage = "")
    }
    onPageChanged: if (active) markWarm(warmSlot(page))
    onActiveChanged: {
        if (active) {
            evictionTimer.stop()
            reclaimTimer.stop()
            markWarm(warmSlot(page))
        } else {
            evictionTimer.restart()
        }
    }
    Timer {
        id: evictionTimer
        interval: 15000
        repeat: false
        onTriggered: {
            if (root.active) return
            const count = Object.keys(root.warmPages).length
            if (!count || (root.keepHome && count === 1 && root.isWarm("overview"))) return
            root.warmPages = root.keepHome ? { "overview": true } : {}
            reclaimTimer.restart()
        }
    }
    // Loaders destroy pages with deleteLater; collect once that has happened
    // so the JavaScript heap actually shrinks instead of waiting for the next
    // allocation-driven collection.
    Timer {
        id: reclaimTimer
        interval: 1500
        repeat: false
        onTriggered: gc()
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

    // Track each Island independently so hidden pages do not keep the
    // memory, disk and temperature timers running on a second monitor.
    readonly property bool metricsVisible: active && (
        (overviewOpen && Config.dashboard.showSystem)
        || page === "system" || (page === "battery" && !BatteryService.available))
    onMetricsVisibleChanged: SystemService.setConsumerVisible(root, metricsVisible)
    Component.onCompleted: {
        if (keepHome) markWarm("overview")
        if (active) markWarm(warmSlot(page))
        SystemService.setConsumerVisible(root, metricsVisible)
    }
    Component.onDestruction: SystemService.setConsumerVisible(root, false)

    function closeTransientUi(): bool {
        const control = controlCenterLoader.item
        if (controlCenterOpen && control && control.closeExpandedSection())
            return true
        return false
    }

    // Reserve a fixed navigation strip throughout asynchronous page creation.
    // Hidden or incubating children cannot contribute transient layout hints.
    Item {
        readonly property int contentInset: root.navigationHeight + Theme.space3
        anchors.fill: parent
        anchors.margins: Theme.space3

        // Three places to browse on the left; actions on the right. Insight
        // pages (weather, calendar, media, system, battery) open from Home
        // cards and keep Home selected.
        Item {
            width: parent.width
            height: root.navigationHeight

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
                    font.features: { "tnum": 1 }
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(18, false)
                    font.letterSpacing: 0.5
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
                // Power opens the full-screen menu (panels/PowerOverlay.qml).
                NavAction {
                    objectName: "nav-session"
                    label: "Power"
                    icon: Icons.power
                    selected: false
                    onActivated: ShellActions.sessionOpenRequested()
                }
            }
        }

        Item {
            id: loadingState
            readonly property var currentLoader: root.notificationsOpen ? notificationsLoader
                : root.captureOpen ? captureLoader
                : root.settingsOpen ? settingsLoader : root.overviewOpen ? overviewLoader
                : root.controlCenterOpen ? controlCenterLoader : insightLoader
            visible: root.active && loadingState.currentLoader.status === Loader.Error
            anchors.fill: parent
            anchors.topMargin: parent.contentInset

            Column {
                anchors.centerIn: parent
                spacing: Theme.space3

                Text {
                    width: Math.min(parent.parent.width - Theme.space5 * 2, 420)
                    horizontalAlignment: Text.AlignHCenter
                    text: "Unable to load this page"
                    color: Theme.surfaceVariantText
                    font.family: Typefaces.soft
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    visible: loadingState.currentLoader.status === Loader.Error
                    anchors.horizontalCenter: parent.horizontalCenter
                    implicitWidth: retryLabel.implicitWidth + Theme.space5 * 2
                    implicitHeight: retryLabel.implicitHeight + Theme.space3 * 2
                    radius: height / 2
                    color: retryHover.hovered ? Theme.fillHover : Theme.fillSelected
                    border.width: 1
                    border.color: Theme.hairline
                    Accessible.role: Accessible.Button
                    Accessible.name: "Retry loading this page"

                    Text {
                        id: retryLabel
                        anchors.centerIn: parent
                        text: "Try again"
                        color: Theme.surfaceText
                        font.family: Typefaces.softMedium
                        font.pixelSize: Theme.textSmall
                    }
                    HoverHandler { id: retryHover }
                    TapHandler { onTapped: root.retryCurrentPage() }
                }
            }
        }

        Item {
            anchors.fill: parent
            anchors.topMargin: parent.contentInset
            opacity: loadingState.currentLoader.status === Loader.Ready ? 1 : 0
            Behavior on opacity {
                enabled: !Config.appearance.reducedMotion
                NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic }
            }

            // Common surfaces are prewarmed; other pages load on demand and stay
            // warm briefly after use. Each comes from its file (source:, not an inline type), so a
            // mistake in one page shows "Unable to load this page" there instead
            // of stopping the whole Island from loading.

            Loader {
                anchors.fill: parent
                asynchronous: true
                id: notificationsLoader
                active: (root.isWarm("notifications") || (root.active && root.notificationsOpen))
                    && root.retryingPage !== "notifications"
                visible: root.notificationsOpen && status === Loader.Ready
                // The Loader owns visibility, but the loaded page also needs its
                // own visible property to change: several pages refresh, reset
                // confirmation state or mark notifications read in
                // onVisibleChanged, which never fires if the item stays
                // "visible" while its Loader is hidden.
                onLoaded: item.visible = Qt.binding(() => root.notificationsOpen)
                source: Qt.resolvedUrl("../panels/NotificationCenter.qml")
            }

            Loader {
                anchors.fill: parent
                asynchronous: true
                id: captureLoader
                active: (root.isWarm("capture") || (root.active && root.captureOpen))
                    && root.retryingPage !== "capture"
                visible: root.captureOpen && status === Loader.Ready
                // The Loader owns visibility, but the loaded page also needs its
                // own visible property to change: several pages refresh, reset
                // confirmation state or mark notifications read in
                // onVisibleChanged, which never fires if the item stays
                // "visible" while its Loader is hidden.
                onLoaded: {
                    item.visible = Qt.binding(() => root.captureOpen)
                    item.monitor = Qt.binding(() => root.monitor)
                    item.dismissRequested.connect(forceDormant => root.dismissRequested(forceDormant))
                }
                source: Qt.resolvedUrl("../panels/CapturePage.qml")
            }

            Loader {
                anchors.fill: parent
                asynchronous: true
                id: settingsLoader
                active: (root.isWarm("settings") || (root.active && root.settingsOpen))
                    && root.retryingPage !== "settings"
                visible: root.settingsOpen && status === Loader.Ready
                // The Loader owns visibility, but the loaded page also needs its
                // own visible property to change: several pages refresh, reset
                // confirmation state or mark notifications read in
                // onVisibleChanged, which never fires if the item stays
                // "visible" while its Loader is hidden.
                onLoaded: {
                    const page = item
                    page.visible = Qt.binding(() => root.settingsOpen)
                    page.section = Qt.binding(() => root.settingsSection)
                    page.sectionChanged.connect(() => root.settingsSection = page.section)
                    page.monitor = Qt.binding(() => root.monitor)
                }
                source: Qt.resolvedUrl("../panels/SettingsPage.qml")
            }

            Loader {
                anchors.fill: parent
                id: overviewLoader
                // Compile Home on the presentation screen without creating
                // its cards. Build them during expansion and finish any
                // pending work when the surface is large enough to show them.
                readonly property bool prepare: root.retryingPage !== "overview"
                    && (root.presentationTarget || active)
                asynchronous: !root.contentVisible || !root.overviewOpen
                active: (root.isWarm("overview") || (root.active && root.overviewOpen))
                    && root.retryingPage !== "overview"
                visible: root.overviewOpen && status === Loader.Ready
                // The Loader owns visibility, but the loaded page also needs its
                // own visible property to change: several pages refresh, reset
                // confirmation state or mark notifications read in
                // onVisibleChanged, which never fires if the item stays
                // "visible" while its Loader is hidden.
                onLoaded: {
                    item.visible = Qt.binding(() => root.overviewOpen)
                    item.pageRequested.connect(page => root.pageSelected(page))
                }
                sourceComponent: prepare
                    ? Qt.createComponent(Qt.resolvedUrl("../panels/Dashboard.qml"), Component.Asynchronous)
                    : null
            }

            Loader {
                anchors.fill: parent
                asynchronous: true
                id: controlCenterLoader
                active: (root.isWarm("control-center") || (root.active && root.controlCenterOpen))
                    && root.retryingPage !== "control-center"
                visible: root.controlCenterOpen && status === Loader.Ready
                // The Loader owns visibility, but the loaded page also needs its
                // own visible property to change: several pages refresh, reset
                // confirmation state or mark notifications read in
                // onVisibleChanged, which never fires if the item stays
                // "visible" while its Loader is hidden.
                onLoaded: item.visible = Qt.binding(() => root.controlCenterOpen)
                source: Qt.resolvedUrl("../panels/ControlCenter.qml")
            }

            Loader {
                anchors.fill: parent
                asynchronous: true
                id: insightLoader
                active: (root.isWarm("insight") || (root.active && root.insightOpen))
                    && root.retryingPage !== "insight"
                visible: root.insightOpen && status === Loader.Ready
                // The Loader owns visibility, but the loaded page also needs its
                // own visible property to change: several pages refresh, reset
                // confirmation state or mark notifications read in
                // onVisibleChanged, which never fires if the item stays
                // "visible" while its Loader is hidden.
                onLoaded: {
                    item.visible = Qt.binding(() => root.insightOpen)
                    item.selectedPage = Qt.binding(() => root.page)
                    item.pageRequested.connect(page => root.pageSelected(page))
                }
                source: Qt.resolvedUrl("../panels/InsightCenter.qml")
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
        radius: height / 2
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
            font.family: Typefaces.headingSemiBold
            font.pixelSize: Config.island.expandedPixelSize(12, false)
            font.weight: Font.DemiBold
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
        radius: height / 2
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
