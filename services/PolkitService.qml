pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The face of minimal-polkit (native/minimal-polkit.c), the session's polkit
// agent. The agent talks to polkitd and polkit's helper; this service only
// shows what it asks and sends back what you type, over the private socket
// $XDG_RUNTIME_DIR/minimal/polkit.sock (one tab-separated line per event).
// The agent runs on its own, so a shell restart never loses a prompt: it is
// replayed on reconnect, and rofi asks while the shell is away.
QtObject {
    id: root

    readonly property string socketPath: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR")
        return runtime ? runtime + "/minimal/polkit.sock" : ""
    }
    readonly property alias connected: agentSocket.connected

    // The request on screen.
    property bool active: false
    property string requestId: ""
    property string message: ""
    property string user: ""
    property string iconName: ""
    property string actionId: ""
    property string prompt: ""
    property bool echo: false
    property bool responseRequired: false
    property string errorText: ""
    property string infoText: ""
    property bool waiting: false

    signal rejected()
    signal finished(string result)

    function decodeField(text: string): string {
        return String(text).replace(/\\(.)/g, (match, c) =>
            c === "t" ? "\t" : c === "n" ? "\n" : c)
    }

    function encodeField(text: string): string {
        return String(text).replace(/\\/g, "\\\\").replace(/\t/g, "\\t")
            .replace(/\n/g, "\\n")
    }

    function reset(): void {
        active = false
        requestId = ""
        message = ""
        user = ""
        iconName = ""
        actionId = ""
        prompt = ""
        echo = false
        responseRequired = false
        errorText = ""
        infoText = ""
        waiting = false
    }

    function handleLine(line: string): void {
        const fields = String(line).split("\t").map(root.decodeField)
        const kind = fields[0]
        const id = fields[1] || ""
        if (kind === "BEGIN") {
            reset()
            requestId = id
            message = fields[2] || "Authentication is required"
            user = fields[3] || ""
            iconName = fields[4] || ""
            actionId = fields[5] || ""
            active = true
            return
        }
        if (id !== requestId)
            return
        if (kind === "PROMPT") {
            prompt = fields[2] || "Password"
            echo = fields[3] === "1"
            responseRequired = true
            waiting = false
        } else if (kind === "ERROR") {
            errorText = fields[2] || ""
            waiting = false
            if (/wrong|fail|incorrect|denied/i.test(errorText))
                root.rejected()
        } else if (kind === "INFO") {
            infoText = fields[2] || ""
        } else if (kind === "DONE") {
            const result = fields[2] || ""
            reset()
            root.finished(result)
        }
    }

    function send(line: string): void {
        if (!connected)
            return
        agent.write(line + "\n")
        agent.flush()
    }

    function submit(secret: string): void {
        if (!connected || !active || !responseRequired || waiting)
            return
        responseRequired = false
        waiting = true
        errorText = ""
        send("RESPOND\t" + requestId + "\t" + encodeField(secret))
    }

    function cancel(): void {
        if (!active)
            return
        send("CANCEL\t" + requestId)
    }

    property Socket agent: Socket {
        id: agentSocket
        path: root.socketPath
        connected: false
        parser: SplitParser {
            onRead: line => root.handleLine(line)
        }
        // The agent replays an open request when the shell (re)connects;
        // one that vanished with the agent is gone.
        onConnectedChanged: {
            if (connected) {
                if (root.reconnect) {
                    root.reconnect.stop()
                    root.reconnect.interval = 2000
                }
            } else {
                root.reset()
                if (root.reconnect && root.socketPath)
                    root.reconnect.start()
            }
        }
    }

    // The agent starts with the session and may come up after the shell, or
    // restart after an update. Each failed try waits longer (up to 30 s), so
    // a session without the agent does not fill the log.
    property Timer reconnect: Timer {
        // The agent accepts one shell at a time. Give the outgoing shell
        // time to release its connection before the first connect on reload.
        interval: 80
        repeat: true
        running: true
        onTriggered: {
            if (!root.socketPath || !root.agent || root.connected) {
                stop()
                return
            }
            interval = Math.max(2000, Math.min(30000, interval * 2))
            root.agent.connected = true
        }
    }
}
