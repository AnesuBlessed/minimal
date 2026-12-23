pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

// Native presentation bridge for notifications.
//
// Quickshell keeps owning the D-Bus NotificationServer, history, actions and
// DND. This singleton forwards the active popup entries to the Rust engine in
// `minimal-native notify daemon` through the built-in notifyctl client, then mirrors the engine's
// atomic JSON snapshot into QML. No notification data is rendered here.
QtObject {
    id: root

    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR")
        ? Quickshell.env("XDG_RUNTIME_DIR") + "/minimal"
        : (Quickshell.env("XDG_CACHE_HOME") || (home + "/.cache"))
            + "/minimal/notify-runtime"
    // Same root as every other service: the checkout this shell runs from,
    // so binaries always match the QML that drives them.
    readonly property string repoRoot: Quickshell.shellDir
    readonly property string nativeBinary: repoRoot + "/build/minimal-native"
    readonly property string clientBinary: repoRoot + "/build/minimal-native"
    readonly property string statePath: runtimeDir + "/notify-state.json"

    property var cards: []
    property bool active: false
    property bool frozen: false
    property int overflow: 0
    property int revision: -1
    property string session: ""
    readonly property int visibleCount: Math.min(root.cards.length, 3)

    signal cardExpired(int id, real timestamp, string reason)

    property var pending: []
    property bool sending: false
    property var currentRequest: null
    property var latestPayload: null
    property var heldSources: ({})
    property bool bridgeFailed: false
    property bool clientReady: false
    property int clientFailures: 0
    property real clientStartedAt: 0
    // A single persistent notifyctl client avoids starting a new process for
    // every state update. If the native client exits, restart it with backoff.
    // Requests still back off separately while the notification daemon is down.
    property int retryDelay: 100

    function enqueue(cmd: string, payload: var): void {
        const request = { cmd: cmd, payload: payload || {} }
        if (cmd === "sync") {
            // The latest full state supersedes older syncs and should not sit
            // behind stale hover traffic or a long retry backoff.
            root.pending = root.pending.filter(item => item.cmd !== "sync")
            root.pending.unshift(request)
            if (retryTimer.running && retryTimer.interval > 100) {
                // Make fresh state retry soon, but keep the timer as a throttle
                // so a burst cannot flood the persistent client with stale syncs.
                retryTimer.interval = 100
                root.retryDelay = 100
            }
        } else if (cmd === "hold" || cmd === "release") {
            const source = request.payload?.source
            root.pending = root.pending.filter(item =>
                !((item.cmd === "hold" || item.cmd === "release")
                    && item.payload?.source === source))
            root.pending.push(request)
        } else {
            root.pending.push(request)
        }
        root.flush()
    }

    function flush(): void {
        if (!root.clientReady || root.sending || retryTimer.running || root.pending.length === 0)
            return
        root.currentRequest = root.pending.shift()
        root.sending = true
        commandProcess.write(root.currentRequest.cmd + "\t"
            + JSON.stringify(root.currentRequest.payload) + "\n")
    }

    function commandReply(line: string): void {
        let reply
        try {
            reply = JSON.parse(line)
        } catch (error) {
            root.commandFailed()
            return
        }
        if (!reply?.ok) {
            root.commandFailed()
            return
        }
        root.sending = false
        root.currentRequest = null
        root.retryDelay = 100
        if (root.bridgeFailed)
            console.info("Minimal notification bridge reconnected")
        root.bridgeFailed = false
        Qt.callLater(root.flush)
    }

    function scheduleClientRestart(): void {
        if (clientRestartTimer.running)
            return
        if (root.clientStartedAt > 0 && Date.now() - root.clientStartedAt > 30000)
            root.clientFailures = 0
        root.clientFailures = Math.min(root.clientFailures + 1, 6)
        clientRestartTimer.interval = Math.min(60000,
            1000 * Math.pow(2, root.clientFailures - 1))
        clientRestartTimer.restart()
    }

    function plain(value: var): string {
        return String(value || "")
            .replace(/<[^>]*>/g, "")
            .replace(/&amp;/g, "&")
            .replace(/&lt;/g, "<")
            .replace(/&gt;/g, ">")
            .replace(/&quot;/g, "\"")
            .trim()
    }

    // Convert service entries into the engine's wire format. Text is capped
    // to bound notification text passed to the local presentation engine.
    function sync(entries: var): void {
        // History is newest first; display the oldest waiting item first.
        const cards = (entries || []).slice().reverse().map(entry => {
            const actions = (entry?.actions || []).filter(action =>
                !!action && root.plain(action.text || "").length > 0)
            return {
                id: Number(entry?.id || 0),
                timestamp: Number(entry?.timestamp || 0),
                key: String(entry?.key || (String(entry?.id || 0) + ":" + String(entry?.timestamp || 0))),
                app: String(entry?.appName || "Application").slice(0, 100),
                title: String(entry?.title || "Notification").slice(0, 256),
                body: String(entry?.body || "").slice(0, 256),
                icon: String(entry?.appIcon || "").slice(0, 256),
                image: String(entry?.image || "").slice(0, 512),
                critical: !!entry?.critical,
                // Every labeled action becomes a card button (drip-style
                // yes/no rows), capped at three by the engine.
                actionLabels: actions.slice(0, 3).map(action =>
                    root.plain(action.text || "").slice(0, 120)),
                actionLabel: actions.length > 0
                    ? root.plain(actions[0].text).slice(0, 120) : "",
                width: Math.max(320, Config.island.mediaWidth - 24),
                height: Config.notifications.cardHeight,
                gap: Config.notifications.cardGap,
                reducedMotion: !!Config.appearance?.reducedMotion,
                timeout: root.timeoutFor(entry)
            }
        })
        root.latestPayload = { cards: cards }
        root.enqueue("sync", root.latestPayload)
    }

    // Honour the sender's expire timeout (`notify-send -t 3000`). -1 asks for
    // the server default and 0 for "never"; both get the configured timeout,
    // since a card that never leaves would hold a slot of the stack forever.
    // A critical alert may ask to stay longer, never shorter.
    function timeoutFor(entry: var): int {
        const fallback = entry?.critical
            ? Config.notifications.criticalTimeout
            : Config.notifications.timeout
        const requested = Number(entry?.expireTimeout)
        if (!Number.isFinite(requested) || requested <= 0)
            return fallback
        const clamped = Math.round(Math.max(1000, Math.min(30000, requested)))
        return entry?.critical ? Math.max(fallback, clamped) : clamped
    }

    function hold(source: string): void {
        if (!source || root.heldSources[source]) return
        root.heldSources = Object.assign({}, root.heldSources, { [source]: true })
        root.enqueue("hold", { source: source })
    }
    function release(source: string): void {
        if (!source || !root.heldSources[source]) return
        const held = Object.assign({}, root.heldSources)
        delete held[source]
        root.heldSources = held
        root.enqueue("release", { source: source })
    }
    function clear(): void { root.enqueue("clear", {}) }

    function dismiss(id: int, timestamp: real): void {
        root.enqueue("dismiss", { id: id, timestamp: timestamp })
    }

    function load(raw: string): void {
        let snapshot
        try {
            snapshot = JSON.parse(raw)
        } catch (error) {
            console.warn("Minimal notify bridge: unreadable snapshot")
            return
        }
        const session = String(snapshot?.session || "")
        if (session !== root.session) {
            root.session = session
            root.revision = -1
            // A restarted engine starts empty, even if no history changed.
            if (root.latestPayload) root.enqueue("sync", root.latestPayload)
            for (const source of Object.keys(root.heldSources))
                root.enqueue("hold", { source: source })
        }
        const revision = Number(snapshot?.revision || 0)
        if (revision <= root.revision)
            return
        root.revision = revision
        root.cards = snapshot?.cards || []
        root.active = !!snapshot?.active
        root.frozen = !!snapshot?.frozen
        root.overflow = Number(snapshot?.overflow || 0)

        for (const expired of (snapshot?.expired || []))
            root.cardExpired(Number(expired?.id || 0), Number(expired?.timestamp || 0),
                String(expired?.reason || "expired"))
    }

    // Restart a stopped daemon with exponential backoff (2 s up to 60 s), so
    // a missing or crashing binary does not respawn every two seconds forever.
    // A daemon that stayed up for 30 s resets the backoff.
    property int daemonFailures: 0
    property real daemonStartedAt: 0

    function scheduleDaemonRestart(): void {
        if (daemonRestartTimer.running)
            return
        if (root.daemonStartedAt > 0 && Date.now() - root.daemonStartedAt > 30000)
            root.daemonFailures = 0
        root.daemonFailures = Math.min(root.daemonFailures + 1, 6)
        daemonRestartTimer.interval = Math.min(60000,
            2000 * Math.pow(2, root.daemonFailures - 1))
        if (root.daemonFailures === 4)
            console.warn("Minimal notify daemon keeps stopping; retrying every",
                daemonRestartTimer.interval / 1000, "s:", root.nativeBinary)
        daemonRestartTimer.restart()
    }

    property Process daemon: Process {
        command: [root.nativeBinary, "notify", "daemon"]
        running: true
        onExited: (exitCode, exitStatus) => {
            root.revision = -1
            root.scheduleDaemonRestart()
        }
        // FailedToStart emits runningChanged but not exited.
        onRunningChanged: {
            if (running)
                root.daemonStartedAt = Date.now()
            else
                root.scheduleDaemonRestart()
        }
    }

    property Timer daemonRestartTimer: Timer {
        interval: 2000
        repeat: false
        onTriggered: {
            if (!root.daemon.running)
                root.daemon.running = true
        }
    }

    function scheduleCommandRetry(): void {
        retryTimer.interval = root.retryDelay
        root.retryDelay = Math.min(2000, root.retryDelay * 2)
        retryTimer.restart()
    }

    function commandFailed(): void {
        if (!root.sending) return
        root.sending = false
        if (!root.bridgeFailed)
            console.warn("Minimal notification bridge unavailable; retrying")
        root.bridgeFailed = true
        // Retry the newest idempotent state rather than a stale sync stream.
        if (root.latestPayload)
            root.pending = root.pending.filter(item => item.cmd !== "sync")
                .concat([{ cmd: "sync", payload: root.latestPayload }])
        if (root.currentRequest?.cmd === "dismiss") {
            const request = root.currentRequest
            root.pending = root.pending.filter(item => !(item.cmd === "dismiss"
                && item.payload?.id === request.payload?.id
                && item.payload?.timestamp === request.payload?.timestamp))
            root.pending.push(request)
        }
        const source = root.currentRequest?.payload?.source
        if (source && (root.currentRequest.cmd === "hold"
                || root.currentRequest.cmd === "release")) {
            root.pending = root.pending.filter(item => item.payload?.source !== source)
            root.pending.push({ cmd: root.heldSources[source] ? "hold" : "release",
                payload: { source: source } })
        }
        root.scheduleCommandRetry()
    }

    property Process commandProcess: Process {
        command: [root.clientBinary, "notifyctl", "--stream"]
        running: true
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => root.commandReply(line)
        }
        stderr: SplitParser {
            onRead: line => console.warn("Minimal notify client:", line)
        }
        onStarted: {
            if (root.clientStartedAt > 0 && Date.now() - root.clientStartedAt > 30000)
                root.clientFailures = 0
            root.clientStartedAt = Date.now()
            root.clientReady = true
            Qt.callLater(root.flush)
        }
        onRunningChanged: if (!running) {
            root.clientReady = false
            if (root.sending) root.commandFailed()
            root.scheduleClientRestart()
        }
        onExited: {
            root.clientReady = false
            if (root.sending) root.commandFailed()
            root.scheduleClientRestart()
        }
    }

    // A stuck client can hold the whole queue even if the process is alive.
    // Stop it and let the normal exit path replay the latest desired state.
    property Timer replyDeadline: Timer {
        interval: 5000
        running: root.sending && root.clientReady
        onTriggered: {
            if (!root.sending || !root.clientReady) return
            root.clientReady = false
            root.commandFailed()
            commandProcess.running = false
        }
    }

    property Timer clientRestartTimer: Timer {
        interval: 1000
        repeat: false
        onTriggered: if (!commandProcess.running) commandProcess.running = true
    }

    property Timer retryTimer: Timer {
        interval: 100
        repeat: false
        onTriggered: root.flush()
    }

    property int stateLoadAttempts: 0
    property Timer stateRetryTimer: Timer {
        interval: 500
        repeat: false
        onTriggered: stateFile.reload()
    }

    property FileView stateFile: FileView {
        path: root.statePath
        watchChanges: true
        blockLoading: true
        preload: true
        printErrors: false
        onLoaded: {
            root.stateLoadAttempts = 0
            root.load(text())
        }
        onFileChanged: reload()
        onLoadFailed: {
            root.cards = []
            root.active = false
            root.overflow = 0
            root.revision = -1
            // The native daemon creates this file just after the shell starts.
            // A watcher opened before creation never sees the file, so retry
            // loading until it exists (then the watch is established).
            if (root.stateLoadAttempts < 20) {
                root.stateLoadAttempts += 1
                stateRetryTimer.restart()
            }
        }
    }
}
