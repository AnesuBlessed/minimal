import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../components"
import "../core"
import "../services"

PanelWindow {
    id: window

    // Fixed for this window's lifetime. IslandHost recreates only this bounded
    // layer surface when the material changes so the compositor namespace and
    // blur rule can switch live without restarting the shell.
    property bool glassLayer: false

    readonly property var monitor: Hyprland.monitorFor(screen)
    readonly property bool monitorEnabled:
        HyprlandService.islandEnabledFor(monitor, screen)
    readonly property bool presentationTarget:
        HyprlandService.shouldPresentOn(monitor, screen)
    // "Display in use": this display is not the one in use, so the Island
    // tucks into the top edge; its space stays reserved.
    readonly property bool parked: HyprlandService.islandParkedOn(monitor, screen)
    // TEMPORARY [AUDIOTRACE] diagnostic (resting-bars freeze): the
    // window-side gates behind motionVisible. Remove with the fix.
    onParkedChanged: {
        console.warn("[AUDIOTRACE] window parked=" + parked + " visible=" + visible
            + " revealOnly=" + islandController.revealOnly)
        if (parked)
            islandController.deactivateForMonitorPolicy()
    }
    onVisibleChanged: console.warn("[AUDIOTRACE] window visible=" + visible
        + " parked=" + parked + " revealOnly=" + islandController.revealOnly)
    // Only entries eligible for a popup are sent to the native stack. History
    // cards suppressed by DND stay in the Notification Center but never arrive.
    readonly property var presentableNotifications:
        (NotificationService.history || []).filter(entry =>
            !!entry?.active && !!entry?.popupEligible && (entry.critical
                ? Config.notifications.allowCriticalAlerts
                : Config.notifications.showPopups
                    && !Config.notifications.doNotDisturb))

    // Keep queued cards from expiring behind a higher-priority surface or an
    // open Island page. Reconcile after state transitions have settled.
    property bool notificationSurfaceHeld: false
    function reconcileNotificationSurface(): void {
        if (!presentationTarget) {
            if (notificationSurfaceHeld) {
                notificationSurfaceHeld = false
                NotificationBridge.release("surface")
            }
            return
        }
        // The notification service is the source of truth for whether a card
        // is waiting. Requiring the native bridge to be active first made the
        // first card (or a card arriving while the bridge restarted) wait for
        // a hover before it appeared.
        const waiting = NotificationService.current
        if (waiting && islandController.visualState !== islandController.notification
                && !islandController.transientActive
                && !islandController.expandedActive
                && !islandController.dismissing
                && !islandController.notificationDismissing)
            islandController.showNotification(waiting.critical)
        const blocked = !!waiting && (islandController.visualState
            !== islandController.notification
            || islandController.notificationDismissing)
        if (blocked && !notificationSurfaceHeld) {
            notificationSurfaceHeld = true
            NotificationBridge.hold("surface")
        } else if (!blocked && notificationSurfaceHeld) {
            notificationSurfaceHeld = false
            NotificationBridge.release("surface")
        }
    }
    onPresentationTargetChanged: {
        if (presentationTarget)
            NotificationBridge.sync(presentableNotifications)
        Qt.callLater(reconcileNotificationSurface)
    }
    Component.onDestruction: if (notificationSurfaceHeld)
        NotificationBridge.release("surface")


    IslandController {
        id: islandController
        // Workspace-fill continues to use the normal resting/auto-hide flow.
        // Only true fullscreen suppresses the lip and uses the invisible edge.
        fullscreen: HyprlandService.trueFullscreenOn(
            window.monitor?.activeWorkspace)
        mediaVisible: MediaService.hoverVisible && Config.island.hoverShowMedia
        // Until the row is built, reserve its configured width. The row can
        // grow to fit the chosen slots, leaving room for attached shoulders.
        hoverContentWidth: window.screenWidth > 0
            ? Math.min(hoverContent.measuredWidth, Math.max(1, window.screenWidth
                - (Config.appearance.islandAttached ? 44 : 0)))
            : hoverContent.measuredWidth
        recordingActive: CaptureService.recording
        availableExpandedWidth: window.screenWidth > 0
            ? Math.max(1, window.screenWidth - (Config.appearance.islandAttached ? 44 : 0)) : 0
        availableExpandedHeight: window.screenHeight > 0
            ? Math.max(1, window.screenHeight - window.margins.top - window.liveEditOffset) : 0
        expandedDetailProgress: expandedHost.item ? expandedHost.item.controlCenterDetailProgress : 0
        expandedDetailTransitionActive:
            !!expandedHost.item && expandedHost.item.controlCenterDetailTransitionActive
    }

    HyprlandFocusGrab {
        windows: [window]
        // The chooser is an external window; release the grab while it is open.
        active: islandController.expandedActive && !AvatarService.selecting
            && !LoginVideoService.choosing
        onCleared: if (!AvatarService.selecting && !LoginVideoService.choosing)
            islandController.dismiss()
    }

    // Keep awake, and while recording the screen: an idle lock would only
    // record the lock screen (locking by hand stops and saves the recording).
    IdleInhibitor {
        window: window
        enabled: IdleService.inhibited || CaptureService.recording
    }


    anchors.top: true
    // A hidden surface must be hosted at the physical edge. A negative child
    // coordinate cannot reveal pixels above a PanelWindow that itself starts
    // below the configured top margin.
    margins.top: islandController.revealOnly || Config.appearance.islandAttached
        ? 0 : Config.island.topMargin
    readonly property bool liveEditActive:
        !!expandedHost.item && expandedHost.item.settingsLivePreviewActive
    readonly property string liveEditMode: expandedHost.item ? expandedHost.item.settingsPreviewMode : ""
    readonly property int liveEditPreviewHeight: liveEditMode === "hover"
        ? Config.island.hoverHeight + Config.island.hoverHeightIncrease
        : Config.island.dormantHeight + Config.island.restHeightIncrease
    readonly property int liveEditOffset: liveEditActive
        ? liveEditPreviewHeight + Theme.space3 : 0
    // ShellScreen dimensions are logical pixels (QScreen geometry), already
    // accounting for compositor scale and rotation. A missing screen is unknown.
    readonly property real screenWidth: screen && screen.width > 0 ? screen.width : 0
    readonly property real screenHeight: screen && screen.height > 0 ? screen.height : 0
    readonly property real desiredWidth: Math.max(Math.round(Config.island.expandedWidth
            * Config.island.expandedScale), Config.island.restMinimumWidth,
        islandController.hoverContentWidth)
        + (Config.appearance.islandAttached ? 44 : 0)
    // The compositor allocates buffers for the whole layer, even where its
    // input mask is empty. Keep a single size for the pill, hover and OSDs.
    // Grow before the first expanded frame, then wait for the actual closing
    // morph (including the preview offset) before returning to the short size.
    readonly property real compactHeight: Math.max(
        Config.island.hoverHeight + Config.island.hoverHeightIncrease,
        Config.island.dormantHeight + Config.island.restHeightIncrease,
        Config.island.osdHeight, Config.island.mediaHeight, Config.island.revealHeight)
    readonly property bool needsTallSurface: islandController.expandedPresentationActive
        || islandController.visualState === islandController.notification
        || islandController.notificationDismissing || liveEditActive
        || surface.height + Math.max(0, surface.y) > compactHeight
    readonly property real tallHeight: Math.max(compactHeight, Math.round((Math.max(
            Config.island.expandedHeight,
            Config.controlCenter.detailExpandedHeight, Config.insights.height,
            Config.dashboard.height,
            Config.settings.height)) * Config.island.expandedScale),
        Config.island.dormantHeight + Config.island.restHeightIncrease
            + Config.notifications.cardGap
            + Config.notifications.stackMax
                * (Config.notifications.cardHeight + Config.notifications.cardGap) + 24)
        + liveEditOffset
    readonly property real desiredHeight: needsTallSurface ? tallHeight : compactHeight
    implicitWidth: screenWidth > 0 ? Math.min(desiredWidth, screenWidth) : desiredWidth
    implicitHeight: screenHeight > 0 ? Math.min(desiredHeight, Math.max(1, screenHeight - margins.top)) : desiredHeight
    color: "transparent"
    visible: monitorEnabled && islandController.shouldShow
    // Notification cards are separate surfaces visually. Do not let the
    // invisible space beside or between them intercept clicks or freeze time.
    readonly property bool notificationInput: islandController.visualState
        === islandController.notification && !islandController.notificationDismissing
    readonly property var notificationInputRects: notificationRegions()
    function notificationRegions(): var {
        if (!notificationInput) return []
        const centerX = surface.x + surface.width / 2
        const top = surface.y + islandController.notificationTopInset
        return (NotificationBridge.cards || []).slice(0, Config.notifications.stackMax)
            .map(card => {
                const usable = Number(card?.morph || 0) >= 0.92 && !card?.exiting
                const w = Math.max(0, Number(card?.width || 0))
                return { x: Math.round(centerX - w / 2),
                    y: Math.round(top + Number(card?.y || 0)),
                    width: usable ? Math.ceil(w) : 0,
                    height: usable ? Math.ceil(Number(card?.height || 0)) : 0 }
            })
    }
    readonly property real notificationHeadHeight: Config.island.dormantHeight
        + Config.island.restHeightIncrease
    readonly property real restingShoulders: Config.appearance.islandAttached
        ? 2 * Math.min(22, Math.max(12, notificationHeadHeight * 0.46)) : 0
    readonly property real notificationHeadWidth: Math.min(Config.island.mediaWidth,
        Math.max(Config.island.dormantWidth, Config.island.restMinimumWidth))
        + restingShoulders
    mask: Region {
        item: window.notificationInput || window.parked ? null
            : islandController.revealOnly ? revealTarget : surface
        Region {
            x: Math.round(surface.x + (surface.width - window.notificationHeadWidth) / 2)
            y: Math.round(surface.y)
            width: window.notificationInput && !islandController.notificationDetached
                ? Math.ceil(window.notificationHeadWidth) : 0
            height: window.notificationInput && !islandController.notificationDetached
                ? Math.ceil(window.notificationHeadHeight) : 0
        }
        Region {
            x: window.notificationInputRects[0]?.x || 0
            y: window.notificationInputRects[0]?.y || 0
            width: window.notificationInputRects[0]?.width || 0
            height: window.notificationInputRects[0]?.height || 0
        }
        Region {
            x: window.notificationInputRects[1]?.x || 0
            y: window.notificationInputRects[1]?.y || 0
            width: window.notificationInputRects[1]?.width || 0
            height: window.notificationInputRects[1]?.height || 0
        }
        Region {
            x: window.notificationInputRects[2]?.x || 0
            y: window.notificationInputRects[2]?.y || 0
            width: window.notificationInputRects[2]?.width || 0
            height: window.notificationInputRects[2]?.height || 0
        }
        Region {
            x: Math.round(surface.x + (surface.width - notificationStack.overflowItem.width) / 2)
            y: Math.round(surface.y + notificationStack.overflowItem.y)
            width: window.notificationInput && NotificationBridge.overflow > 0
                ? Math.ceil(notificationStack.overflowItem.width) : 0
            height: window.notificationInput && NotificationBridge.overflow > 0
                ? Math.ceil(notificationStack.overflowItem.height) : 0
        }
    }
    // Reserve only the resting geometry across transitions. Hovering and
    // opening panels must not move the windows underneath a taller pill.
    exclusiveZone: monitorEnabled
            && !islandController.revealOnly
            && !(Config.island.autoHide
                && islandController.overlayWithoutReservation)
        ? Config.island.reservedSpace + Config.island.restHeightIncrease
        : 0

    // One namespace per material, so a Hyprland layer rule can treat Glass
    // and Solid differently. hypr/rules.lua currently frosts both: Solid's
    // translucent parts stay blurred, so nothing behind the Island is
    // readable.
    WlrLayershell.namespace: window.glassLayer
        ? "minimal:island:glass" : "minimal:island"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: islandController.expandedActive
        ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    onMonitorEnabledChanged: {
        if (!monitorEnabled)
            islandController.deactivateForMonitorPolicy()
    }

    IslandSurface {
        id: surface
        property real powerPulse: 0
        property color powerPulseColor: Theme.success
        readonly property bool dormantPresentation:
            islandController.visualState === islandController.dormant
        compactGlass: dormantPresentation ? 1 : 0

        x: Math.round((parent.width - width) / 2)
        opacity: window.parked ? 0 : 1
        Behavior on opacity {
            NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic }
        }
        y: liveEditActive ? liveEditOffset
            : islandController.revealOnly || window.parked
                // The hidden reveal belongs to the display edge; normal top
                // margin is restored only after pointer reveal.
                ? -height
                : 0
        bodyWidth: islandController.targetWidth
        height: islandController.targetHeight
        bodyVisible: !(islandController.visualState === islandController.notification
            && notificationStack.hasVisibleContent)
        attached: Config.appearance.islandAttached
        radius: Theme.radiusLarge * (islandController.visualState
            === islandController.expanded ? islandController.effectiveExpandedScale : 1)
        outlineWidth: Config.island.borderEnabled
            ? Config.island.borderThickness * (islandController.visualState
                === islandController.expanded ? islandController.effectiveExpandedScale : 1)
            : 0
        fillColor: Qt.tint(Qt.alpha(Theme.surfaceContainer, dormantPresentation
                ? 0.88 : Config.appearance.surfaceOpacity),
            Qt.alpha(powerPulseColor, powerPulse * 0.46))
        outlineColor: Qt.tint(Qt.alpha(Theme.outlineVariant, dormantPresentation
                ? (Theme.dark ? 0.38 : 0.32)
                : (Theme.dark ? 0.62 : 0.48)),
            Qt.alpha(powerPulseColor, powerPulse * 0.82))

        // Reach the page's empty margins sooner on expansion. Keep the full
        // settling time, and the existing curve for hover, OSDs and closing.
        readonly property int sizeEasing: islandController.expandedActive
            ? Easing.OutQuint : Animations.emphasizedEase
        // Switching pages moves a much shorter distance than opening the
        // Island. A full opening morph here holds a ready page behind the clip.
        readonly property int sizeDuration: islandController.expandedActive && expandedFrame.presented
            ? Math.round(Animations.fast * 0.6) : Config.animations.surfaceMorph
        Behavior on bodyWidth {
            enabled: islandController.visualState !== islandController.notification
            NumberAnimation {
                duration: surface.sizeDuration
                easing.type: surface.sizeEasing
            }
        }
        Behavior on height {
            enabled: !islandController.expandedDetailTransitionActive
                && islandController.visualState !== islandController.notification
            NumberAnimation {
                duration: surface.sizeDuration
                easing.type: surface.sizeEasing
            }
        }

        Behavior on y {
            enabled: !islandController.immediateHiddenTransition
            NumberAnimation {
                duration: Config.animations.surfaceMorph
                easing.type: Animations.emphasizedEase
            }
        }

        FocusScope {
            id: contentFocus
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: surface.bodyWidth
            focus: islandController.expandedActive
            Keys.onEscapePressed: {
                if (!expandedHost.item || !expandedHost.item.closeTransientUi())
                    islandController.dismiss(true)
            }

            Item {
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(Config.island.dormantWidth,
                    Config.island.restMinimumWidth)
                height: Config.island.dormantHeight
                    + Config.island.restHeightIncrease
                enabled: !islandController.dismissing
                    && islandController.visualState === islandController.dormant
                opacity: enabled ? 1 : 0
                IslandDormant {
                    id: dormantContent
                    motionVisible: window.visible && !window.parked && !islandController.revealOnly
                    anchors.fill: parent
                    onCaptureRequested: islandController.openPage("capture")
                    onMediaRequested: islandController.openPage("media-center")
                }
                Behavior on opacity { NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic } }
            }

            Loader {
                id: hoverContent
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                readonly property real measuredWidth: item?.implicitWidth ?? Config.island.hoverWidth
                width: islandController.hoverContentWidth
                height: Config.island.hoverHeight
                    + Config.island.hoverHeightIncrease
                enabled: !islandController.dismissing
                    && islandController.visualState === islandController.hover
                opacity: enabled ? 1 : 0
                // Keep the measured width through the exit fade and while the
                // editor needs it. Only the visible row should load artwork.
                active: enabled || opacity > 0
                    || (window.liveEditActive && window.liveEditMode === "hover")
                sourceComponent: IslandHover {
                    monitor: window.monitor
                    artworkActive: hoverContent.enabled || hoverContent.opacity > 0
                }
                Behavior on opacity { NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic } }
            }

            Item {
                anchors.top: parent.top
                // Keep expanded content at stable final geometry while the
                // containing surface clips across its enter/exit morph.
                x: Math.round((parent.width - width * scale) / 2)
                width: islandController.expandedContentWidth
                height: islandController.expandedContentHeight
                transformOrigin: Item.TopLeft
                scale: islandController.effectiveExpandedScale
                // The surface clips its children while growing. Fade in only
                // once that clip is inside the page's empty outer margins.
                id: expandedFrame
                property bool presented: false
                onEnabledChanged: if (enabled) presented = true
                onVisibleChanged: if (!visible) presented = false
                readonly property bool fitsSurface:
                    surface.bodyWidth >= (width - 2 * Theme.space3) * scale
                    && surface.height >= (height - Theme.space3) * scale
                enabled: islandController.expandedActive && fitsSurface
                opacity: enabled ? 1 : 0
                // Opacity alone leaves the pages visible to Qt. Let the
                // exit fade finish, then stop artwork, rings and page timers.
                visible: islandController.expandedActive || opacity > 0
                Loader {
                    id: expandedHost
                    anchors.fill: parent
                    focus: true
                    // The first expansion leaves time to build the navigation
                    // and page loaders. Keep them for later visits so the
                    // pages retain their own eviction timers and focus.
                    property string initialSection: "appearance"
                    readonly property bool requested: islandController.expandedActive
                        || (window.presentationTarget && Config.appearance.reducedMotion)
                    active: false
                    asynchronous: !expandedFrame.fitsSurface && !Config.appearance.reducedMotion
                    onRequestedChanged: if (requested) active = true
                    sourceComponent: IslandExpanded {
                        monitor: window.monitor
                        presentationTarget: window.presentationTarget
                        contentVisible: expandedFrame.enabled
                        settingsSection: expandedHost.initialSection
                        page: islandController.expandedPage
                        active: islandController.expandedActive
                        onPageSelected: selectedPage =>
                            islandController.expandedPage = selectedPage
                        onDismissRequested: forceDormant =>
                            islandController.dismiss(forceDormant)
                    }
                }
                Behavior on opacity {
                    enabled: islandController.dismissing || expandedFrame.fitsSurface
                    NumberAnimation {
                        duration: islandController.dismissing ? Animations.fast
                            : Math.round(Animations.fast * 0.7)
                        easing.type: Easing.OutCubic
                    }
                }
            }

            Item {
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: Config.island.osdWidth
                height: Config.island.osdHeight
                enabled: islandController.transientActive
                    && islandController.visualState !== islandController.media
                    && islandController.visualState !== islandController.notification
                    && islandController.visualState !== islandController.screenshot
                opacity: enabled ? 1 : 0
                IslandOSD {
                    anchors.fill: parent
                    kind: islandController.transientState
                    level: islandController.transientLevel
                    muted: islandController.transientMuted
                    deviceName: islandController.transientDeviceName
                }
                Behavior on opacity { NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic } }
            }

            Item {
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: Config.island.mediaWidth
                height: Config.island.mediaHeight
                enabled: islandController.visualState === islandController.media
                opacity: enabled ? 1 : 0
                // Load during the fade in. Releasing the whole card after
                // the fade out also drops its artwork and position watcher.
                Loader {
                    anchors.fill: parent
                    active: parent.enabled || parent.opacity > 0
                    asynchronous: !Config.appearance.reducedMotion && parent.opacity < 1
                    source: Qt.resolvedUrl("IslandMedia.qml")
                }
                Behavior on opacity { NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic } }
            }

            Item {
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: Config.island.mediaWidth
                height: islandController.notificationContentHeight
                enabled: islandController.visualState === islandController.notification
                    && !islandController.notificationDismissing
                opacity: islandController.visualState === islandController.notification
                    && !islandController.notificationDismissing ? 1 : 0
                NotifyStack {
                    id: notificationStack
                    visible: parent.enabled || parent.opacity > 0
                    restSlot: dormantContent.slotKind
                    anchors.fill: parent
                    onOpenHistory: islandController.openPage("notifications")
                }
                Behavior on opacity {
                    NumberAnimation {
                        duration: Animations.fast
                        easing.type: Animations.standardEase
                    }
                }
            }

            Loader {
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: Config.island.osdWidth
                height: Config.island.osdHeight
                enabled: islandController.visualState === islandController.screenshot
                opacity: enabled ? 1 : 0
                active: enabled || opacity > 0
                source: Qt.resolvedUrl("IslandCaptureFeedback.qml")
                Behavior on opacity { NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic } }
            }

        }

        HoverHandler {
            onHoveredChanged: hovered ? islandController.enter() : islandController.leave()
        }
        TapHandler {
            enabled: !islandController.expandedPresentationActive
                && islandController.visualState !== islandController.notification
                && !(islandController.visualState === islandController.dormant
                    && dormantContent.slotHovered)
            onTapped: islandController.toggleExpanded()
        }


        SequentialAnimation {
            id: powerConnectedPulse
            NumberAnimation {
                target: surface
                property: "powerPulse"
                from: 0
                to: 1
                duration: Config.animations.profileFeedbackRise
                easing.type: Easing.OutCubic
            }
            PauseAnimation {
                duration: Config.animations.profileFeedbackHold
            }
            NumberAnimation {
                target: surface
                property: "powerPulse"
                to: 0
                duration: Config.animations.profileFeedbackFade
                easing.type: Easing.OutQuart
            }
        }
    }

    // The target remains at the physical edge while hidden/fullscreen. The
    // visual lip is optional and is always suppressed over fullscreen content.
    Rectangle {
        id: revealTarget
        readonly property real restingBodyWidth: Math.max(
            Config.island.dormantWidth, Config.island.restMinimumWidth)
        visible: islandController.revealOnly && !window.liveEditActive
        x: Math.round((parent.width - width) / 2)
        y: 0
        width: restingBodyWidth + window.restingShoulders
        height: Config.island.revealHeight
        color: "transparent"
        clip: Config.appearance.islandAttached

        HoverHandler {
            onHoveredChanged: hovered ? islandController.enter()
                : islandController.leave()
        }

        Loader {
            anchors.horizontalCenter: parent.horizontalCenter
            active: revealTarget.visible && Config.island.showRevealLip && !islandController.fullscreen
            sourceComponent: Config.appearance.islandAttached ? attachedReveal : revealStrip
        }
        Component {
            id: revealStrip
            Surface {
                width: revealTarget.width
                height: revealTarget.height
                radius: height / 2
                solidColor: Qt.alpha(Theme.surfaceContainer, 0.88)
                solidBorderColor: Qt.alpha(Theme.outlineVariant,
                    Theme.dark ? 0.38 : 0.32)
            }
        }
        // Clip the resting surface to the top slice, keeping the same shoulders.
        Component {
            id: attachedReveal
            IslandSurface {
                bodyWidth: revealTarget.restingBodyWidth
                height: window.notificationHeadHeight
                attached: true
                radius: Theme.radiusLarge
                outlineWidth: Config.island.borderEnabled
                    ? Config.island.borderThickness : 0
                compactGlass: 1
                fillColor: Qt.alpha(Theme.surfaceContainer, 0.88)
                outlineColor: Qt.alpha(Theme.outlineVariant,
                    Theme.dark ? 0.38 : 0.32)
            }
        }
    }

    // The editor is the only place that needs a second full preview surface.
    Loader {
        anchors.horizontalCenter: parent.horizontalCenter
        active: window.liveEditActive
        enabled: false
        opacity: active ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Animations.normal; easing.type: Easing.OutCubic } }
        sourceComponent: IslandSurface {
            id: liveEditPreview
            bodyWidth: window.liveEditMode === "hover"
                ? islandController.hoverContentWidth
                : Math.max(Config.island.dormantWidth,
                    Config.island.restMinimumWidth)
            height: window.liveEditPreviewHeight
            attached: Config.appearance.islandAttached
            radius: Theme.radiusLarge
            outlineWidth: Config.island.borderEnabled
                ? Config.island.borderThickness : 0
            compactGlass: window.liveEditMode === "rest" ? 1 : 0
            fillColor: Qt.alpha(Theme.surfaceContainer,
                Config.appearance.surfaceOpacity)
            outlineColor: Qt.alpha(Theme.outlineVariant,
                Theme.dark ? 0.62 : 0.48)

            Loader {
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: liveEditPreview.bodyWidth
                sourceComponent: window.liveEditMode === "hover" ? hoverPreview : restPreview
            }
            Component {
                id: restPreview
                IslandDormant {}
            }
            Component {
                id: hoverPreview
                IslandHover { monitor: window.monitor }
            }

            Behavior on bodyWidth {
                NumberAnimation {
                    duration: Config.animations.surfaceMorph
                    easing.type: Animations.emphasizedEase
                }
            }
            Behavior on height {
                NumberAnimation {
                    duration: Config.animations.surfaceMorph
                    easing.type: Animations.emphasizedEase
                }
            }
        }
    }

    Connections {
        target: islandController
        function onVisualStateChanged(): void {
            if (islandController.expandedActive)
                Qt.callLater(() => contentFocus.forceActiveFocus())
            Qt.callLater(window.reconcileNotificationSurface)
        }
        function onTransientDismissAnimationFinished(): void {
            if (window.presentationTarget)
                NotificationService.completeTransientDismiss()
        }
    }

    Connections {
        target: ShellActions
        function onControlCenterToggleRequested(): void {
            if (window.presentationTarget)
                islandController.togglePage("control-center")
        }
        function onControlCenterOpenRequested(): void {
            if (window.presentationTarget)
                islandController.openPage("control-center")
        }
        function onControlCenterCloseRequested(): void {
            islandController.closePage("control-center")
        }
        // The power menu is its own full-screen surface; opening it
        // tucks the Island away.
        function onSessionToggleRequested(): void {
            islandController.dismiss(false)
        }
        function onSessionOpenRequested(): void {
            islandController.dismiss(false)
        }
        function onNotificationsToggleRequested(): void {
            if (window.presentationTarget)
                islandController.togglePage("notifications")
        }
        function onNotificationsOpenRequested(): void {
            if (window.presentationTarget)
                islandController.openPage("notifications")
        }
        function onNotificationsCloseRequested(): void {
            islandController.closePage("notifications")
        }
        function onCaptureOpenRequested(): void {
            if (window.presentationTarget)
                islandController.openPage("capture")
        }
        function onCaptureCloseRequested(): void {
            islandController.closePage("capture")
        }
        function onSettingsOpenRequested(section): void {
            if (window.presentationTarget) {
                if (expandedHost.item)
                    expandedHost.item.settingsSection = section || "appearance"
                else
                    expandedHost.initialSection = section || "appearance"
                islandController.openPage("settings")
            }
        }
        function onSettingsCloseRequested(): void {
            islandController.closePage("settings")
        }
        function onInsightOpenRequested(page): void {
            if (!window.presentationTarget)
                return
            // Without a battery the "battery" page is the Power page.
            islandController.openPage(page)
        }
        function onInsightCloseRequested(): void {
            if (islandController.dashboardPage || islandController.insightPage)
                islandController.dismiss()
        }
    }

    Connections {
        target: CaptureService
        function onScreenshotFinished(success, path, copied): void {
            if (window.presentationTarget
                    && CaptureService.statusMessage !== "Screenshot cancelled")
                islandController.showCaptureFeedback()
        }
        function onRecordingFinished(success, path): void {
            if (window.presentationTarget
                    && !(islandController.expandedActive
                        && islandController.expandedPage === "capture"))
                islandController.showCaptureFeedback()
        }
    }

    Connections {
        target: AudioService
        function onOutputLevelChanged(level, muted, deviceName): void {
            if (window.presentationTarget)
                islandController.showVolume(level, muted, deviceName)
        }
        function onMicrophoneLevelChanged(level, muted, deviceName): void {
            if (window.presentationTarget)
                islandController.showMicrophone(level, muted, deviceName)
        }
    }

    Connections {
        target: BrightnessService
        function onBrightnessChanged(level, deviceName): void {
            if (window.presentationTarget)
                islandController.showBrightness(level, deviceName)
        }
    }

    Connections {
        target: PowerProfileService
        function onProfileSelected(level, profileName): void {
            if (window.presentationTarget)
                islandController.showPowerProfile(level, profileName)
        }
    }

    Connections {
        target: BatteryService
        function onPowerConnected(): void {
            if (window.presentationTarget) {
                surface.powerPulseColor = Theme.success
                powerConnectedPulse.restart()
            }
        }
        function onPowerDisconnected(): void {
            if (window.presentationTarget) {
                surface.powerPulseColor = Theme.error
                powerConnectedPulse.restart()
            }
        }
    }

    Connections {
        target: MediaService
        function onPresentationRequested(): void {
            if (Config.media.enabled && window.presentationTarget)
                islandController.showMedia()
        }
        function onPresentationDismissRequested(): void {
            if (islandController.visualState === islandController.media)
                islandController.clearTransient()
        }
    }

    Connections {
        target: NotificationService
        function onPresentationRequested(critical): void {
            if (window.presentationTarget)
                islandController.showNotification(critical)
        }
        function onPresentationDismissRequested(): void {
            if (islandController.visualState === islandController.notification)
                islandController.expireTransientNotification()
        }
        function onTransientDismissRequested(): void {
            islandController.dismissTransientNotification()
        }
        function onActivationCompleted(): void {
            if (islandController.visualState === islandController.notification)
                islandController.dismissTransientNotification()
            else if (islandController.expandedPage === "notifications")
                islandController.dismiss(true)
        }
        function onHistoryChanged(): void {
            if (window.presentationTarget)
                NotificationBridge.sync(window.presentableNotifications)
        }
        function onPreferencesChanged(): void {
            if (!window.presentationTarget)
                return
            // SettingsStore writes the JSON file first; let Config's watcher
            // observe it before recomputing which entries may pop.
            Qt.callLater(() => NotificationBridge.sync(
                window.presentableNotifications))
        }
    }

    Connections {
        target: NotificationBridge
        function onCardExpired(id, timestamp, reason): void {
            const entry = (NotificationService.history || []).find(candidate =>
                candidate.id === id && candidate.timestamp === timestamp)
            if (entry?.active) {
                if (reason === "dismissed") NotificationService.dismiss(entry)
                else NotificationService.expire(entry)
            }
        }
        function onActiveChanged(): void {
            if (!window.presentationTarget) return
            if (!NotificationBridge.active
                    && islandController.visualState === islandController.notification)
                islandController.expireTransientNotification()
            else if (NotificationBridge.active && NotificationService.current)
                islandController.showNotification(NotificationService.current.critical)
            Qt.callLater(window.reconcileNotificationSurface)
        }
    }
}
