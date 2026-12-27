pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import QtCore
import Quickshell.Services.Notifications
import "../core"

QtObject {
    id: root

    readonly property bool serverEnabled: Config.notifications.enabled
    readonly property bool doNotDisturb: Config.notifications.doNotDisturb
    property var history: []
    property var current: null
    property var pendingExactFocus: null
    property var pendingTransientDismiss: null
    property var pendingUpdates: ({})
    property bool updateScheduled: false

    // Unread = entries that arrived but have never been seen in the
    // Notification Center. The bell and the dashboard chip light on this,
    // not on the raw history length.
    property int unread: 0
    readonly property int count: history.length
    readonly property bool hasCurrent: current !== null
    readonly property bool currentCritical: current?.critical ?? false

    // History survives shell reloads. Live entries (with a D-Bus source) are
    // serialized without their source/actions; entries restored from disk
    // are passive history only. FileView owns the atomic write below.
    property bool historyLoaded: false

    signal presentationRequested(bool critical)
    signal presentationDismissRequested()
    // Emitted before removal so a transient click can tear down its overlay
    // before the generic current-cleared signal exposes any hover state.
    signal transientDismissRequested()
    signal activationCompleted()
    signal preferencesChanged()

    // The pictures to try beside a notification, best first; empty when
    // there is no real one. Apps often name a theme icon that is not
    // installed (fish's `done` plugin, for one); Quickshell would draw its
    // magenta-and-black "missing" checkerboard for those, so every icon name
    // is checked first. Cards move to the next candidate if one fails to
    // load, and hide the icon slot when none is left.
    function iconCandidates(image: string, appIcon: string): var {
        const found = []
        for (const value of [image, appIcon]) {
            const source = resolveIcon(value)
            if (source.length > 0 && !found.includes(source))
                found.push(source)
        }
        return found
    }

    function resolveIcon(value: string): string {
        const text = String(value || "").trim()
        if (text.length === 0)
            return ""
        if (text.startsWith("image://icon/")) {
            let name = ""
            try {
                name = decodeURIComponent(text.slice(13))
            } catch (error) {
                return ""
            }
            return Quickshell.iconPath(name, true) || ""
        }
        if (text.startsWith("/"))
            return "file://" + text.split("/").map(part => encodeURIComponent(part)).join("/")
        // Local sources only: a sender must not make the shell fetch URLs.
        if (text.startsWith("file://") || text.startsWith("image://"))
            return text
        if (text.includes(":") || text.includes("/"))
            return ""
        return Quickshell.iconPath(text, true) || ""
    }

    // FileView paths are QUrls ("file:///..."), but shell commands need a
    // plain local path. Decode any percent-escapes as well.
    function localPath(value: string): string {
        let path = String(value || "")
        if (path.indexOf("file://") === 0)
            path = decodeURIComponent(path.substring(7))
        return path
    }

    function plainText(value: string): string {
        return (value || "")
            .replace(/<img\b[^>]*>/gi, "")
            .replace(/<br\s*\/?>/gi, " ")
            .replace(/<[^>]+>/g, "")
            .replace(/&amp;/g, "&")
            .replace(/&lt;/g, "<")
            .replace(/&gt;/g, ">")
            .replace(/&quot;/g, "\"")
            .trim()
    }

    // Drop the rows before dismissing their sources. A synchronous closed()
    // signal must not reinsert a removed row or write the history again.
    function keepHistory(entries, limit: int): void {
        history = entries.slice(0, limit)
        for (let i = limit; i < entries.length; ++i) {
            const removed = entries[i]
            if (removed.active && removed.source)
                removed.source.dismiss()
        }
        if (current && !history.some(item => item.id === current.id
                && item.timestamp === current.timestamp)) {
            current = history.find(item => item.active && item.popupEligible) || null
            if (!current)
                presentationDismissRequested()
        }
        unread = history.filter(item => item.unread).length
        persistHistory()
    }

    function receive(notification: Notification): void {
        if (!notification)
            return

        notification.tracked = true
        const critical = notification.urgency === NotificationUrgency.Critical
        const shouldPresent = critical ? Config.notifications.allowCriticalAlerts
            : Config.notifications.showPopups && !doNotDisturb
        const entry = {
            id: notification.id,
            source: notification,
            appName: String(notification.appName || "Application").slice(0, 200),
            appIcon: String(notification.appIcon || "").slice(0, 512),
            desktopEntry: String(notification.desktopEntry || "").slice(0, 512),
            image: String(notification.image || "").slice(0, 512),
            title: (plainText(notification.summary) || "Notification").slice(0, 4096),
            body: plainText(notification.body).slice(0, 4096),
            urgency: notification.urgency,
            critical: critical,
            // The sender offers an inline reply (chat apps, mail clients).
            // It needs the live D-Bus object, so it is not persisted.
            hasInlineReply: !!notification.hasInlineReply,
            inlineReplyPlaceholder: String(notification.inlineReplyPlaceholder || "").slice(0, 200),
            // Milliseconds as sent over D-Bus; -1 = server default, 0 = never.
            expireTimeout: Number(notification.expireTimeout ?? -1),
            popupEligible: shouldPresent,
            timestamp: Date.now(),
            // Preserve unlabeled `default` actions: many applications use
            // those specifically for clicking the notification body.
            actions: (notification.actions || []).filter(action => !!action),
            active: true,
            unread: true
        }

        entry.key = String(entry.id) + ":" + String(entry.timestamp)
        entry.provenance = HyprlandService.identityProvenance(
            entry.desktopEntry, entry.appName)
        keepHistory([entry].concat(history.filter(existing => existing.id !== entry.id)),
            Config.notifications.historyLimit)
        SoundService.notificationArrived(critical, notification.hints)
        // Quickshell updates the existing object for replaces_id; it does not
        // emit another onNotification. Coalesce property signals into one update.
        const schedule = () => root.scheduleSourceUpdate(notification.id)
        notification.summaryChanged.connect(schedule)
        notification.bodyChanged.connect(schedule)
        notification.appNameChanged.connect(schedule)
        notification.appIconChanged.connect(schedule)
        notification.desktopEntryChanged.connect(schedule)
        notification.imageChanged.connect(schedule)
        notification.urgencyChanged.connect(schedule)
        notification.actionsChanged.connect(schedule)
        // Inline reply is newer than the rest of the API; a quickshell
        // without it must still deliver notifications.
        if (notification.hasInlineReplyChanged)
            notification.hasInlineReplyChanged.connect(schedule)
        if (notification.inlineReplyPlaceholderChanged)
            notification.inlineReplyPlaceholderChanged.connect(schedule)
        notification.closed.connect(reason => {
            const live = root.history.find(item => item.source === notification)
            if (live) root.markClosed(live.id, live.timestamp)
        })

        if (shouldPresent) {
            current = entry
            presentationRequested(entry.critical)
        }
    }

    function scheduleSourceUpdate(id: int): void {
        pendingUpdates[String(id)] = true
        if (updateScheduled) return
        updateScheduled = true
        Qt.callLater(flushSourceUpdates)
    }

    function flushSourceUpdates(): void {
        const ids = pendingUpdates
        pendingUpdates = ({})
        updateScheduled = false
        let newest = null
        let changed = false
        const next = history.map(old => {
            if (!ids[String(old.id)] || !old.active || !old.source) return old
            changed = true
            const n = old.source
            const critical = n.urgency === NotificationUrgency.Critical
            const eligible = critical ? Config.notifications.allowCriticalAlerts
                : Config.notifications.showPopups && !doNotDisturb
            const updated = Object.assign({}, old, {
                appName: String(n.appName || "Application").slice(0, 200),
                appIcon: String(n.appIcon || "").slice(0, 512),
                desktopEntry: String(n.desktopEntry || "").slice(0, 512),
                image: String(n.image || "").slice(0, 512),
                title: (plainText(n.summary) || "Notification").slice(0, 4096),
                body: plainText(n.body).slice(0, 4096),
                urgency: n.urgency, critical: critical, popupEligible: eligible,
                expireTimeout: Number(n.expireTimeout ?? -1),
                actions: (n.actions || []).filter(action => !!action),
                hasInlineReply: !!n.hasInlineReply,
                inlineReplyPlaceholder: String(n.inlineReplyPlaceholder || "").slice(0, 200),
                timestamp: Math.max(Date.now(), old.timestamp + 1), unread: true
            })
            updated.provenance = HyprlandService.identityProvenance(
                updated.desktopEntry, updated.appName)
            if (eligible && !newest) newest = updated
            return updated
        })
        // A queued update can arrive after a close or eviction.
        if (!changed) return
        history = next
        unread = history.filter(entry => entry.unread).length
        persistHistory()
        if (newest) {
            current = newest
            presentationRequested(newest.critical)
        } else if (current && ids[String(current.id)]) {
            current = history.find(entry => entry.active && entry.popupEligible) || null
            if (!current) presentationDismissRequested()
        }
    }

    function markAllRead(): void {
        if (unread === 0)
            return
        history = history.map(entry => Object.assign({}, entry, { unread: false }))
        unread = 0
        persistHistory()
    }

    // Post a card straight from the shell, without a D-Bus sender: the
    // what's-new notice after an update. It becomes a normal history entry
    // (and pops up when popups are on), exactly like a real notification.
    function showCard(title: string, body: string, appName: string, urgency, image, silent): void {
        const critical = urgency === NotificationUrgency.Critical
        const shouldPresent = critical ? Config.notifications.allowCriticalAlerts
            : Config.notifications.showPopups && !doNotDisturb
        const entry = {
            id: -1, // shell-generated: never coalesces with a D-Bus id
            source: null,
            appName: String(appName || "Minimal").slice(0, 200),
            appIcon: "",
            desktopEntry: "",
            image: String(image || ""),
            title: String(title || "Minimal").slice(0, 4096),
            body: String(body || "").slice(0, 4096),
            urgency: urgency,
            critical: critical,
            hasInlineReply: false,
            inlineReplyPlaceholder: "",
            expireTimeout: -1,
            popupEligible: shouldPresent,
            timestamp: Date.now(),
            actions: [],
            active: true,
            unread: true
        }
        entry.key = "shell:" + String(entry.timestamp)
        entry.provenance = HyprlandService.identityProvenance(
            entry.desktopEntry, entry.appName)
        keepHistory([entry].concat(history), Config.notifications.historyLimit)
        SoundService.notificationArrived(critical,
            silent ? { "suppress-sound": true } : null)
        if (shouldPresent) {
            current = entry
            presentationRequested(entry.critical)
        }
    }

    // Clipboard copy confirmation sent over the shell control socket, silent
    // like the notify-send card it replaces.
    function showClipboard(body: string, image): void {
        showCard("Clipboard", body, "Minimal", 1, image, true)
    }

    // Quickshell's image handles expire with their D-Bus notification.
    // Retain filesystem images and theme icons across shell restarts.
    function persistentImage(value): string {
        const source = String(value || "")
        return source.startsWith("image://qsimage/") ? "" : source
    }

    function serializeEntry(entry): var {
        // Live D-Bus objects cannot cross a reload; keep plain data only.
        return {
            id: entry.id,
            appName: entry.appName,
            appIcon: entry.appIcon,
            desktopEntry: entry.desktopEntry || "",
            image: persistentImage(entry.image),
            title: entry.title,
            body: entry.body,
            urgency: entry.urgency ?? 1,
            critical: !!entry.critical,
            timestamp: entry.timestamp,
            provenance: entry.provenance || null,
            // Persist only passive rows. Closing a live source changes
            // nothing on disk and needs no synchronous history rewrite.
            active: false,
            unread: !!entry.unread
        }
    }

    function persistHistory(): void {
        if (!historyLoaded)
            return
        historyFile.setText(JSON.stringify({
            version: 1,
            unread: unread,
            history: history.slice(0, Config.notifications.historyLimit)
                .map(entry => serializeEntry(entry))
        }))
    }

    function loadHistory(): void {
        let parsed = null
        try {
            parsed = JSON.parse(historyFile.text() || "{}")
        } catch (error) {
            parsed = null
        }
        if (parsed && parsed.version === 1 && Array.isArray(parsed.history)) {
            // Restored entries have no live D-Bus source; clear their action
            // list (actions cannot survive a reload) and drop entries older
            // than two days so stale rows never resurface as popups.
            const cutoff = Date.now() - 2 * 24 * 60 * 60 * 1000
            const legacyUnread = Math.max(0, Number(parsed.unread || 0))
            history = parsed.history.filter(entry => Number(entry.timestamp) >= cutoff)
                .slice(0, Config.notifications.historyLimit)
                .map((entry, index) => Object.assign({}, entry, {
                    source: null, actions: [], active: false, popupEligible: false,
                    image: persistentImage(entry.image),
                    hasInlineReply: false, inlineReplyPlaceholder: "",
                    unread: entry.unread === undefined ? index < legacyUnread : !!entry.unread
                }))
            unread = history.filter(entry => entry.unread).length
        }
        historyLoaded = true
    }

    function markClosed(id: int, timestamp: double): void {
        // dismiss() and expire() can deliver closed() synchronously.
        const index = history.findIndex(item => item.id === id
            && item.timestamp === timestamp && item.active)
        if (index < 0) return
        const next = history.slice()
        const entry = next[index]
        next[index] = Object.assign({}, entry, { active: false, source: null, actions: [],
            image: persistentImage(entry.image),
            hasInlineReply: false, inlineReplyPlaceholder: "" })
        history = next
        if (current?.id === id && current?.timestamp === timestamp) {
            current = history.find(entry => entry.active && entry.popupEligible && (entry.critical
                ? Config.notifications.allowCriticalAlerts
                : Config.notifications.showPopups && !doNotDisturb)) || null
            if (!current)
                presentationDismissRequested()
        }
    }

    function dismiss(entry): void {
        if (!entry)
            return
        if (entry.source)
            entry.source.dismiss()
        markClosed(entry.id, entry.timestamp)
    }

    function expire(entry): void {
        if (!entry) return
        if (entry.source) entry.source.expire()
        markClosed(entry.id, entry.timestamp)
    }

    function visibleActions(entry): var {
        return (entry?.actions || []).filter(action =>
            plainText(action?.text || "").length > 0)
    }

    // An inline reply needs the live D-Bus notification and the API call;
    // restored history rows, shell-generated cards and a quickshell without
    // the call cannot answer.
    function canReply(entry): bool {
        return !!entry?.source && !!entry.hasInlineReply
            && typeof entry.source.sendInlineReply === "function"
    }

    function sendReply(entry, text): void {
        const reply = String(text || "").trim()
        if (!canReply(entry) || reply.length === 0)
            return
        // A future quickshell could drop or rename the call. Fail the reply,
        // not the whole notification service.
        if (typeof entry.source.sendInlineReply !== "function") {
            console.warn("Minimal: this quickshell has no inline reply API; open the app instead")
            return
        }
        try {
            entry.source.sendInlineReply(reply)
        } catch (error) {
            console.warn("Minimal: inline reply failed:", error)
            return
        }
        // The server closes a non-resident notification after the reply and
        // emits `closed`, which marks the card inactive. Closing it here as
        // well would touch an already-deleted notification.
    }

    function queueExactFocus(provenance): void {
        pendingExactFocus = provenance
        exactFocusTimer.restart()
    }

    // The installed application a notification came from, if any.
    function desktopEntryFor(entry): var {
        if (typeof DesktopEntries === "undefined" || !entry)
            return null
        const id = String(entry.desktopEntry || "").replace(/\.desktop$/i, "")
        let app = id.length > 0 ? DesktopEntries.byId(id) : null
        if (!app && typeof DesktopEntries.heuristicLookup === "function") {
            const name = id || String(entry.appName || "")
            app = name.length > 0 && name !== "Application"
                ? DesktopEntries.heuristicLookup(name) : null
        }
        return app && !app.noDisplay ? app : null
    }

    function canActivate(entry): bool {
        if (!entry)
            return false
        if ((entry.actions || []).some(action => action?.identifier === "default"))
            return true
        return HyprlandService.hasValidExactProvenance(entry.provenance)
            || HyprlandService.identityProvenance(entry.desktopEntry, entry.appName) !== null
            || desktopEntryFor(entry) !== null
    }

    // Clicking a notification takes you to the app it came from:
    // 1. the exact window that sent it, if it is still open;
    // 2. otherwise the app's own "default" action (it may open the right
    //    chat or tab) and the app's open window, most recently used first;
    // 3. otherwise the app is opened from its desktop entry.
    // The Island's focus grab is released first (requestTransientDismiss),
    // then the window is focused once the grab is gone.
    function activate(entry): bool {
        if (!entry)
            return false
        if (HyprlandService.hasValidExactProvenance(entry.provenance)) {
            requestTransientDismiss(entry)
            activationCompleted()
            queueExactFocus(entry.provenance)
            return true
        }
        const defaultAction = (entry.actions || []).find(action =>
            action?.identifier === "default")
        if (defaultAction)
            defaultAction.invoke()
        const live = HyprlandService.identityProvenance(entry.desktopEntry, entry.appName)
        if (live || defaultAction) {
            requestTransientDismiss(entry)
            activationCompleted()
            if (live)
                queueExactFocus(live)
            return true
        }
        const app = desktopEntryFor(entry)
        if (app) {
            app.execute()
            requestTransientDismiss(entry)
            activationCompleted()
            return true
        }
        return false
    }

    function invokeAction(entry, index: int): void {
        const actions = visibleActions(entry)
        const action = actions.length > index ? actions[index] : null
        if (action)
            action.invoke()
    }

    function remove(entry): void {
        if (!entry)
            return
        // A transient dismissal may finish after the sender replaced the row.
        const index = history.findIndex(item => item.id === entry.id
            && item.timestamp === entry.timestamp)
        if (index < 0) return
        const next = history.slice()
        const removed = next.splice(index, 1)[0]
        history = next
        if (removed.active && removed.source)
            removed.source.dismiss()
        unread = history.filter(item => item.unread).length
        persistHistory()
        if (current?.id === entry.id && current?.timestamp === entry.timestamp) {
            current = history.find(item => item.active && item.popupEligible && (item.critical
                ? Config.notifications.allowCriticalAlerts
                : Config.notifications.showPopups && !doNotDisturb)) || null
            if (!current)
                presentationDismissRequested()
        }
    }

    function requestTransientDismiss(entry): void {
        if (!entry)
            return
        if (current?.id !== entry.id || current?.timestamp !== entry.timestamp) {
            remove(entry)
            return
        }
        if (pendingTransientDismiss)
            return
        pendingTransientDismiss = entry
        transientDismissRequested()
    }

    function completeTransientDismiss(): void {
        const entry = pendingTransientDismiss
        pendingTransientDismiss = null
        if (entry)
            remove(entry)
    }

    function clearHistory(): void {
        keepHistory(history, 0)
    }

    function toggleDoNotDisturb(): void {
        setDoNotDisturb(!doNotDisturb)
    }

    // Suppressed cards remain in history but must not replay later just
    // because the user switches DND or alerts back on.
    function suppressPopups(critical: bool): void {
        history = history.map(entry => entry.critical === critical
            ? Object.assign({}, entry, { popupEligible: false }) : entry)
        if (current && current.critical === critical) {
            current = history.find(entry => entry.active && entry.popupEligible) || null
            if (!current)
                presentationDismissRequested()
        }
    }

    function setDoNotDisturb(enabled: bool): void {
        SettingsStore.setNotificationToggle("doNotDisturb", enabled)
        if (enabled) suppressPopups(false)
        preferencesChanged()
    }

    function setShowPopups(enabled: bool): void {
        SettingsStore.setNotificationToggle("showPopups", enabled)
        if (!enabled) suppressPopups(false)
        preferencesChanged()
    }

    function setAllowCriticalAlerts(enabled: bool): void {
        SettingsStore.setNotificationToggle("allowCriticalAlerts", enabled)
        if (!enabled) suppressPopups(true)
        preferencesChanged()
    }

    function setDuration(key: string, milliseconds: real): void {
        SettingsStore.setNotificationDuration(key, milliseconds)
        preferencesChanged()
    }

    function setHistoryLimit(limit: real): void {
        if (SettingsStore.setNotificationHistoryLimit(limit)) {
            keepHistory(history, Math.round(Math.max(20, Math.min(100, limit))))
        }
    }

    function resetPreferences(): void {
        SettingsStore.resetNotifications()
        keepHistory(history, 50)
        preferencesChanged()
    }

    Component.onCompleted: {
        loadHistory()
        loadWhatsNew()
    }

    property Timer exactFocusTimer: Timer {
        // IslandController releases HyprlandFocusGrab after Animations.fast.
        interval: Animations.fast + 40
        repeat: false
        onTriggered: {
            const provenance = root.pendingExactFocus
            root.pendingExactFocus = null
            if (provenance)
                HyprlandService.focusExactProvenance(provenance)
        }
    }

    property FileView historyFile: FileView {
        path: StandardPaths.writableLocation(
            StandardPaths.GenericStateLocation) + "/minimal/notifications.json"
        watchChanges: false
        blockLoading: true
        blockWrites: true
        atomicWrites: true
        printErrors: false
        onSaveFailed: error => console.warn("Minimal notification history:",
            FileViewError.toString(error))
    }

    // The what's-new notice left by an update (minimal-update writes
    // whats-new.json). Read once at startup; posted as a card and removed so
    // it shows exactly once, on the first login after the update.
    property FileView whatsNewFile: FileView {
        path: StandardPaths.writableLocation(
            StandardPaths.GenericStateLocation) + "/minimal/whats-new.json"
        watchChanges: false
        blockLoading: true
        blockWrites: false
        atomicWrites: false
        printErrors: false
    }

    function loadWhatsNew(): void {
        let parsed = null
        try {
            parsed = JSON.parse(whatsNewFile.text() || "")
        } catch (error) {
            parsed = null
        }
        if (parsed && typeof parsed.title === "string" && typeof parsed.body === "string") {
            showCard(parsed.title, parsed.body, "Minimal",
                parsed.urgent ? NotificationUrgency.Critical : NotificationUrgency.Normal)
            // Remove the file so the notice is shown only once.
            whatsNewRemove.command = ["rm", "-f", localPath(whatsNewFile.path)]
            whatsNewRemove.running = true
        }
    }

    property Process whatsNewRemove: Process {
        running: false
    }

    property Instantiator serverInstances: Instantiator {
        model: root.serverEnabled ? 1 : 0

        delegate: NotificationServer {
            keepOnReload: false
            persistenceSupported: true
            bodySupported: true
            bodyMarkupSupported: false
            bodyHyperlinksSupported: false
            bodyImagesSupported: false
            actionsSupported: true
            actionIconsSupported: false
            // Minimal draws `image` hints (album art, photos) as a preview.
            // bodyImages is markup inside the body, which stays plain text.
            imageSupported: true
            // Chat and mail clients register an "inline-reply" action; the
            // card shows a reply field for it.
            inlineReplySupported: true

            onNotification: notification => root.receive(notification)
        }
    }
}
