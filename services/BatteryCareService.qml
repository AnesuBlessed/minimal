pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The battery charge limit, kept by TLP (scripts/battery-care.sh). The
// firmware stops charging at the limit while the charger stays connected,
// which slows battery wear. What can be chosen depends on the laptop: a stop
// level (ThinkPad, ASUS, Dell, ...) or a vendor mode with a fixed level
// (Lenovo IdeaPad conservation mode, Samsung battery life extender).
QtObject {
    id: root

    property bool supported: false
    property bool checked: false
    // "percent", "switch" or "none".
    property string kind: "none"
    property var optionIds: []
    // The configured limit: "off", "on" (switch) or a level such as "80".
    property string limit: "off"
    property int fixedLevel: 0
    property string plugin: ""
    property string reason: ""
    property bool busy: false
    property string pendingLimit: ""
    property string message: ""
    property string error: ""
    property real statusCheckedAt: 0
    property bool probeTried: false

    readonly property bool limitActive: supported && limit !== "off"
    // The level charging stops at, or 0 when it is off or not known (a
    // conservation mode whose level the firmware does not report).
    readonly property int limitPercent: !limitActive ? 0
        : kind === "switch" ? fixedLevel
        : Number(limit) || 0
    readonly property string limitLabel: labelFor(limit)
    readonly property var options: optionIds.map(id => ({ id: id, label: labelFor(id) }))
    // One line for Settings: the state, what is happening, or why not.
    readonly property string summary: {
        if (busy)
            return pendingLimit === "full" ? "Lifting the limit once…"
                : pendingLimit === "" ? "Checking this laptop…" : "Applying…"
        if (error.length > 0)
            return error
        if (!checked)
            return "Checking this laptop…"
        if (!supported)
            return reason || "This laptop offers no charge limit"
        if (reason.length > 0)
            return reason
        if (!limitActive)
            return "Charges to 100%"
        if (kind === "switch")
            return fixedLevel > 0 ? "Stops charging at " + fixedLevel + "% to protect the battery"
                : "Stops at the firmware's level (usually 60 or 80%) to protect the battery"
        return "Stops charging at " + limit + "% to protect the battery"
    }

    function labelFor(id: string): string {
        if (id === "off")
            return "Off"
        if (id === "on")
            return fixedLevel > 0 ? fixedLevel + "%" : "On"
        return id + "%"
    }

    // Read the state at most every 15 s (forced after a change).
    function refreshStatus(force: bool): void {
        const now = Date.now()
        if (statusQuery.running || (!force && now - statusCheckedAt < 15000))
            return
        statusCheckedAt = now
        statusQuery.running = true
    }

    function parseStatus(text: string): var {
        const values = {}
        for (const line of String(text || "").split("\n")) {
            const split = line.indexOf("=")
            if (split > 0)
                values[line.slice(0, split)] = line.slice(split + 1)
        }
        return values
    }

    function applyStatus(text: string): void {
        const values = parseStatus(text)
        if (!values.supported)
            return
        checked = values.supported !== "unknown"
            || (values.tool !== "tlp" || values.helper !== "yes" || probeTried)
        supported = values.supported === "yes"
        kind = values.kind || "none"
        optionIds = String(values.options || "").split(",").filter(id => id.length > 0)
        limit = values.limit || "off"
        fixedLevel = Number(values.fixed) || 0
        plugin = values.plugin || ""
        reason = values.reason || ""
        // Installed but never asked (the installer could not reach TLP):
        // ask once now; polkit needs no password for it.
        if (values.supported === "unknown" && values.tool === "tlp"
                && values.helper === "yes" && !probeTried) {
            probeTried = true
            run(["probe"], "")
        }
    }

    function setLimit(id: string): void {
        if (busy || !supported || optionIds.indexOf(id) < 0 || id === limit)
            return
        run(["set", id], id)
    }

    // Charge to 100% once; the limit comes back when the charger is
    // unplugged or at the next boot.
    function fullChargeOnce(): void {
        if (busy || !limitActive)
            return
        run(["fullcharge"], "full")
    }

    function run(args: var, pending: string): void {
        busy = true
        pendingLimit = pending
        error = ""
        message = ""
        action.command = [Quickshell.shellDir + "/scripts/battery-care.sh"].concat(args)
        action.running = true
    }

    function finish(code: int, out: string, err: string): void {
        busy = false
        const lines = String(err || "").trim().split("\n").filter(line => line.length > 0)
        if (code === 0) {
            message = String(out || "").trim().split("\n").pop() || ""
            if (pendingLimit.length > 0 && pendingLimit !== "full")
                limit = pendingLimit
        } else if (code === 126 || code === 127) {
            // pkexec: the request was dismissed or not authorised.
            error = "Not authorised to change the charge limit"
        } else {
            error = lines.length > 0 ? lines[lines.length - 1] : "The charge limit could not be changed"
        }
        pendingLimit = ""
        refreshStatus(true)
    }

    property Process statusQuery: Process {
        command: [Quickshell.shellDir + "/scripts/battery-care.sh", "status"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyStatus(text)
        }
    }

    property Process action: Process {
        property string out: ""
        property string err: ""
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.action.out = text
        }
        stderr: StdioCollector {
            onStreamFinished: root.action.err = text
        }
        onExited: (code, status) => root.finish(code, out, err)
        onRunningChanged: if (running) {
            out = ""
            err = ""
        }
    }

    // One-shot: flips eventsEnabled on and does the first status read.
    property Timer startupGuard: Timer {
        interval: 1500
        repeat: false
        running: !root.eventsEnabled
        onTriggered: root.refreshStatus(true)
    }
}
