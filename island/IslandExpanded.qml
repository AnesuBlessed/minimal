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
    // Pages are destroyed when their Loader goes inactive, so switching tabs
    // used to rebuild the whole page (Settings: ~450 ms on this hardware).
    // While the island is expanded, a page that has been opened once stays
    // built for the rest of that session, making every later switch instant.
    // Collapsing the island clears the set, so idle RAM does not accumulate.
    property var warmPages: ({})
    function markWarm(id: string): void {
        if (warmPages[id])
            return
        const next = Object.assign({}, warmPages)
        next[id] = true
        warmPages = next
    }
    function warmSlot(which: string): string {
        return which === "weather" || which === "calendar"
            || which === "media-center" || which === "system"
            || which === "battery" ? "insight" : which
    }
    function isWarm(id: string): bool {
        // Dormant: keep only the page that is currently selected, exactly as
        // before. Expanded: keep every page visited during this session.
        return root.active ? warmPages[id] === true : root.page === id
    }
    onPageChanged: root.markWarm(root.warmSlot(page))
    onActiveChanged: {
        if (root.active) {
            // One assignment: clearing and re-marking separately would make
            // the current Loader inactive for a frame and rebuild the page.
            const current = root.warmSlot(root.page)
            const next = ({})
            next[current] = true
            warmPages = next
        } else {
            warmPages = ({})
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
    readonly property bool clipboardOpen: page === "clipboard"
    readonly property bool identityPickerOpen: page === "identity-image"
    property string identityReturnPage: "overview"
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

    // Wake the SystemService metrics timers only while a page that shows
    // them is actually on screen. `active` matters: page stays "overview"
    // even while the island is dormant, so omitting it left the 1s/2s/30s
    // /proc and disk timers running behind a closed surface all day.
    Component.onCompleted: {
        SystemService.consumerVisible = Qt.binding(
            () => root.active && (root.overviewOpen || root.insightOpen))
        root.markWarm(root.warmSlot(root.page))
    }

    function openIdentityPicker(): void {
        if (identityPickerOpen) {
            pageSelected(identityReturnPage)
            return
        }
        identityReturnPage = page
        pageSelected("identity-image")
    }

    function closeIdentityPicker(): void {
        if (!identityPickerOpen)
            return
        pageSelected(identityReturnPage)
    }

    function closeTransientUi(): bool {
        if (identityPickerOpen) {
            closeIdentityPicker()
            return true
        }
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
                    }

                    HoverHandler { id: sessionNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.sessionOpen
                            ? "overview" : "session")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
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
                    }

                    HoverHandler { id: captureNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.captureOpen
                            ? "overview" : "capture")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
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
                    }

                    HoverHandler { id: notificationsNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.notificationsOpen
                            ? "overview" : "notifications")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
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
                    }

                    HoverHandler { id: controlsNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.controlCenterOpen
                            ? "overview" : "control-center")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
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
                    }

                    HoverHandler { id: overviewNavHover }
                    TapHandler {
                        onTapped: root.pageSelected("overview")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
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
                    }

                    HoverHandler { id: insightsNavHover }
                    TapHandler {
                        onTapped: root.pageSelected(root.insightOpen ? "overview" : "weather")
                    }

                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }

                Rectangle {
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

        // Every page below is lazy: the Loader only builds the component
        // tree while its page is open. Idle RAM and startup time drop by
        // the combined weight of the unloaded pages; the cost is one frame
        // of build time on a page's first open. The overview Dashboard is
        // the resting page, so it still loads immediately.

        Loader {
            asynchronous: true
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            active: root.isWarm("notifications")
            visible: root.notificationsOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: NotificationCenter {
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
        }

        Loader {
            asynchronous: true
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            active: root.isWarm("capture")
            visible: root.captureOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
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
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            id: sessionLoader
            active: root.isWarm("session")
            visible: root.sessionOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: SessionPage {
                Layout.fillWidth: true
                Layout.fillHeight: true
                onDismissRequested: root.dismissRequested(false)
            }
        }

        Loader {
            asynchronous: true
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            id: settingsLoader
            active: root.isWarm("settings")
            visible: root.settingsOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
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
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            active: root.isWarm("overview")
            visible: root.overviewOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: Dashboard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                onPageRequested: page => root.pageSelected(page)
            }
        }

        Loader {
            asynchronous: true
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            id: controlCenterLoader
            active: root.isWarm("control-center")
            visible: root.controlCenterOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: ControlCenter {
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
        }

        Loader {
            asynchronous: true
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            active: root.isWarm("insight")
            visible: root.insightOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: InsightCenter {
                selectedPage: root.page
                Layout.fillWidth: true
                Layout.fillHeight: true
                onPageRequested: page => root.pageSelected(page)
            }
        }

        Loader {
            asynchronous: true
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            active: root.isWarm("identity-image")
            visible: root.identityPickerOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: WallpaperPage {
                monitor: root.monitor
                selectionMode: true
                Layout.fillWidth: true
                Layout.fillHeight: true
                onSelectionCompleted: root.closeIdentityPicker()
                onCancelRequested: root.closeIdentityPicker()
            }
        }

        Loader {
            asynchronous: true
            onLoaded: console.log("PERF ready", Date.now())
            onVisibleChanged: if (visible) console.log("PERF shown", Date.now())
            onActiveChanged: if (active) console.log("PERF active", Date.now())
            active: root.isWarm("clipboard")
            visible: root.clipboardOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: ClipboardPage {
                Layout.fillWidth: true
                Layout.fillHeight: true
                onCloseRequested: root.pageSelected("overview")
            }
        }
    }
}
