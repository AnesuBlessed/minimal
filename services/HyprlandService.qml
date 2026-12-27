pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "../core"

QtObject {
    id: root

    readonly property var focusedMonitor: Hyprland.focusedMonitor
    readonly property var focusedWorkspace: Hyprland.focusedWorkspace
    readonly property var focusedToplevel: Hyprland.activeToplevel
    readonly property var monitors: Hyprland.monitors?.values || []
    readonly property var connectedMonitors: monitors.slice().sort((left, right) =>
        left.id - right.id)
    readonly property var workspaces: Hyprland.workspaces?.values || []
    readonly property var toplevels: Hyprland.toplevels?.values || []

    readonly property int activeWorkspaceId: focusedWorkspace?.id ?? 0
    readonly property bool fullscreen: focusedWorkspace?.hasFullscreen ?? false
    // Hyprland's client JSON encodes true fullscreen as 1 and workspace-fill
    // (the `fullscreen, 1` dispatcher mode) as 2. Keep this distinction at
    // the service boundary so UI surfaces do not need to inspect IPC maps.
    // Keep teardown safe when the compositor releases its focused toplevel
    // before this singleton. Avoid calling JS on a disappearing object.
    readonly property int focusedFullscreenMode: focusedToplevel?.lastIpcObject?.fullscreen ?? 0
    readonly property string focusedWindow: focusedToplevel?.title || ""
    readonly property string focusedApplication: focusedToplevel
        ? (applicationName(focusedToplevel) || "Application") : "Desktop"
    readonly property var occupiedWorkspaces: workspaces.filter(workspace =>
        (workspace?.toplevels?.values?.length || 0) > 0)
    readonly property var urgentWorkspaces: workspaces.filter(workspace => workspace?.urgent ?? false)
    readonly property var primaryMonitor: resolvePrimaryMonitor()
    readonly property string primaryMonitorName: primaryMonitor?.name || ""
    readonly property bool primaryPreferenceAvailable:
        Config.displays.primaryMonitor === "auto"
            || connectedMonitors.some(monitor =>
                monitor?.name === Config.displays.primaryMonitor)

    signal contextChanged()
    signal windowClosed()
    signal topologyChanged()
    signal displayHotplugged()

    function applicationName(toplevel): string {
        if (!toplevel)
            return "Desktop"

        const ipc = toplevel.lastIpcObject || {}
        return String(ipc.class || ipc.initialClass || toplevel.wayland?.appId || "Application")
    }

    function monitorFor(screen) {
        return Hyprland.monitorFor(screen)
    }

    function validAddress(value): bool {
        return /^0x[0-9a-f]+$/i.test(String(value || ""))
    }

    function stableClientId(toplevel): string {
        // Current Hyprland client maps do not guarantee a stable client ID.
        // Preserve one only if a future backend explicitly supplies it.
        const value = toplevel?.lastIpcObject?.stableId
        return value === undefined || value === null || String(value).length === 0
            ? "" : String(value)
    }

    // Provenance by app identity: match a notification's desktopEntry/appName
    // against live toplevel classes. Exact-window focus stays honest because
    // activate() revalidates the snapshot against the live toplevel list.
    // Names an app may go by: "org.mozilla.Thunderbird.desktop" also matches
    // a window class "thunderbird", "Google Chrome" also "google-chrome".
    function identityKeys(desktopEntry, appName): var {
        const keys = []
        const add = value => {
            const key = String(value || "").trim().toLowerCase()
            if (key.length > 0 && keys.indexOf(key) < 0)
                keys.push(key)
        }
        const entry = String(desktopEntry || "").replace(/\.desktop$/i, "")
        const name = String(appName || "")
        add(entry)
        add(entry.split(".").pop())
        add(name)
        add(name.replace(/\s+/g, "-"))
        add(name.replace(/\s+/g, ""))
        return keys
    }

    function identityProvenance(desktopEntry, appName, availableToplevels): var {
        const keys = identityKeys(desktopEntry, appName)
        if (keys.length === 0)
            return null
        const matches = value => {
            const text = String(value || "").toLowerCase()
            return text.length > 0 && (keys.indexOf(text) >= 0
                || keys.indexOf(text.split(".").pop()) >= 0)
        }
        const candidates = (availableToplevels || toplevels).filter(toplevel => {
            const ipc = toplevel?.lastIpcObject || {}
            if (!validAddress(toplevel?.lastIpcObject?.address || toplevel?.address))
                return false
            return matches(ipc.class) || matches(ipc.initialClass)
                || matches(toplevel?.wayland?.appId)
        })
        if (candidates.length === 0)
            return null
        // Prefer the app's focused window, then the one used most recently.
        const recency = toplevel => {
            const id = Number(toplevel?.lastIpcObject?.focusHistoryID)
            return Number.isFinite(id) && id >= 0 ? id : Number.MAX_SAFE_INTEGER
        }
        const focused = candidates.find(candidate => candidate?.activated)
        const candidate = focused
            || candidates.slice().sort((a, b) => recency(a) - recency(b))[0]
        return { address: String(candidate.lastIpcObject?.address || candidate.address),
            pid: Number(candidate.lastIpcObject?.pid) || 0,
            stableId: stableClientId(candidate) }
    }

    function snapshotToplevelForPid(pid: int, availableToplevels): var {
        const requestedPid = Number(pid)
        if (!Number.isInteger(requestedPid) || requestedPid <= 0)
            return null
        const candidates = (availableToplevels || toplevels).filter(toplevel =>
            Number(toplevel?.lastIpcObject?.pid) === requestedPid
                && validAddress(toplevel?.lastIpcObject?.address || toplevel?.address))
        if (candidates.length !== 1)
            return null
        const candidate = candidates[0]
        return { address: String(candidate.lastIpcObject?.address || candidate.address),
            pid: requestedPid, stableId: stableClientId(candidate) }
    }

    function exactProvenanceTarget(provenance, availableToplevels): var {
        if (!provenance || !validAddress(provenance.address))
            return null
        const pid = Number(provenance.pid)
        if (!Number.isInteger(pid) || pid <= 0)
            return null
        const stableId = String(provenance.stableId || "")
        const candidates = (availableToplevels || toplevels).filter(toplevel => {
            const ipc = toplevel?.lastIpcObject || {}
            const address = String(ipc.address || toplevel?.address || "")
            return address === provenance.address && Number(ipc.pid) === pid
                && (stableId.length === 0 || stableClientId(toplevel) === stableId)
        })
        if (candidates.length !== 1)
            return null
        return candidates[0]
    }

    function hasValidExactProvenance(provenance, availableToplevels): bool {
        return exactProvenanceTarget(provenance, availableToplevels) !== null
    }

    function exactProvenanceFocusCommand(provenance, availableToplevels): string {
        const target = exactProvenanceTarget(provenance, availableToplevels)
        const address = String(target?.lastIpcObject?.address || target?.address || "")
        if (!validAddress(address))
            return ""
        return "hl.dsp.focus({ window = "
            + JSON.stringify("address:" + address) + " })"
    }

    function focusExactProvenance(provenance): bool {
        const command = exactProvenanceFocusCommand(provenance)
        if (!command)
            return false
        // The command is built only after the live toplevel still matches the
        // captured address, PID, and stable client identity.
        Hyprland.dispatch(command)
        return true
    }

    function fullscreenModeOn(workspace): int {
        const toplevels = workspace?.toplevels?.values || []
        for (const toplevel of toplevels) {
            const mode = Number(toplevel?.lastIpcObject?.fullscreen ?? 0)
            if (mode > 0)
                return mode
        }
        return 0
    }

    function trueFullscreenOn(workspace): bool {
        return fullscreenModeOn(workspace) === 1
    }

    function monitorIsFocused(monitor): bool {
        return monitor !== null && monitor !== undefined
            && focusedMonitor !== null && focusedMonitor !== undefined
            && monitor.id === focusedMonitor.id
    }

    function resolvePrimaryMonitor(): var {
        if (connectedMonitors.length === 0)
            return null
        if (Config.displays.primaryMonitor !== "auto") {
            const preferred = connectedMonitors.find(monitor =>
                monitor?.name === Config.displays.primaryMonitor)
            if (preferred)
                return preferred
        }
        const internal = connectedMonitors.find(monitor =>
            /^(eDP|LVDS|DSI)-/i.test(monitor?.name || ""))
        return internal || connectedMonitors[0]
    }

    function monitorIsPrimary(monitor): bool {
        return monitor !== null && monitor !== undefined
            && primaryMonitor !== null && primaryMonitor !== undefined
            && monitor.id === primaryMonitor.id
    }

    // all: an Island on every display, popups on the one in use.
    // focused: the Island shows on the display in use and moves with you
    // (Island.qml parks the others, keeping their space so windows never
    // resize when you change display).
    // primary: one Island, always on the primary display.
    //
    // Until Hyprland reports a focused monitor (Hyprland not answering yet,
    // or another compositor, as in the CI smoke test) the first screen stands
    // in as both focused and primary. Otherwise the Island, the password
    // dialog and the power menu would have nowhere to appear. (The monitor
    // list itself is no sign: Quickshell's monitorFor() adds a placeholder
    // per screen before Hyprland has answered.)
    readonly property bool monitorsKnown: focusedMonitor !== null && focusedMonitor !== undefined
    function isFallbackScreen(screen): bool {
        const first = Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
        return !!screen && !!first && screen.name === first.name
    }

    function islandEnabledFor(monitor, screen): bool {
        if (!monitorsKnown)
            return Config.displays.islandPolicy !== "primary" || isFallbackScreen(screen)
        return Config.displays.islandPolicy !== "primary" || monitorIsPrimary(monitor)
    }

    function islandParkedOn(monitor, screen): bool {
        if (!monitorsKnown)
            return Config.displays.islandPolicy === "focused" && !isFallbackScreen(screen)
        return Config.displays.islandPolicy === "focused" && !monitorIsFocused(monitor)
    }

    function shouldPresentOn(monitor, screen): bool {
        if (!monitorsKnown)
            return isFallbackScreen(screen)
        return Config.displays.islandPolicy === "primary"
            ? monitorIsPrimary(monitor) : monitorIsFocused(monitor)
    }

    function setIslandPolicy(policy: string): bool {
        return SettingsStore.setIslandMonitorPolicy(policy)
    }

    function setPrimaryMonitor(monitorName: string): bool {
        return SettingsStore.setPrimaryMonitor(monitorName)
    }

    function resetDisplayPreferences(): void {
        SettingsStore.resetDisplays()
    }

    // Hyprland also sends the activewindow pair on title changes. The v2
    // address distinguishes a real focus switch from terminal progress.
    // Quickshell still publishes titles through the live toplevel.
    property string lastFocusAddress: ""
    readonly property var windowEvents: ["closewindow",
        "focusedmon", "focusedmonv2", "fullscreen", "openwindow", "urgent",
        "workspace", "workspacev2"]
    readonly property var topologyEvents: ["monitoradded", "monitoraddedv2",
        "monitorremoved", "monitorremovedv2", "configreloaded"]
    function focusMoved(address: string): bool {
        if (address === lastFocusAddress)
            return false
        lastFocusAddress = address
        return true
    }
    function refreshWindows(): void {
        Hyprland.refreshToplevels()
    }
    property Connections hyprlandEvents: Connections {
        target: Hyprland
        function onFocusedMonitorChanged(): void { root.contextChanged() }
        function onFocusedWorkspaceChanged(): void { root.contextChanged() }
        function onActiveToplevelChanged(): void { root.contextChanged() }
        function onRawEvent(event): void {
            if (event.name === "closewindow") root.windowClosed()
            if (event.name === "activewindowv2" ? root.focusMoved(event.data)
                    : root.windowEvents.indexOf(event.name) !== -1) {
                Qt.callLater(root.refreshWindows)
                root.contextChanged()
            }
            if (root.topologyEvents.indexOf(event.name) !== -1) {
                if (event.name !== "configreloaded") root.displayHotplugged()
                root.topologyChanged()
                root.contextChanged()
            }
        }
    }

    Component.onCompleted: Hyprland.refreshToplevels()

    property IpcHandler displayIpc: IpcHandler {
        target: "displays"

        function status(): string {
            return "POLICY=" + Config.displays.islandPolicy
                + " PRIMARY=" + root.primaryMonitorName
                + " CONNECTED=" + root.connectedMonitors.length
        }

        function policy(policy: string): string {
            return root.setIslandPolicy(policy)
                ? "DISPLAY_POLICY_UPDATED" : "DISPLAY_POLICY_REJECTED"
        }

        function primary(monitorName: string): string {
            return root.setPrimaryMonitor(monitorName)
                ? "PRIMARY_MONITOR_UPDATED" : "PRIMARY_MONITOR_REJECTED"
        }

        function reset(): string {
            root.resetDisplayPreferences()
            return "DISPLAY_PREFERENCES_RESET"
        }
    }
}
