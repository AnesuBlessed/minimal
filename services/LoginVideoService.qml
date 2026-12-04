pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Keep the chooser/conversion alive if Settings closes or a monitor changes.
Singleton {
    id: root
    property bool busy: false
    property bool choosing: false
    property bool error: false
    property string message: ""

    function run(action: string): void {
        if (busy) return
        error = false
        message = action === "choose" ? "Choose a video; conversion may take a while." : "Restoring the default…"
        choosing = action === "choose"
        busy = true
        process.command = [Quickshell.shellDir + "/scripts/login-videoctl.sh", action]
        process.running = true
    }
    property Process process: Process {
        stdout: StdioCollector { id: output }
        stderr: StdioCollector { id: errors }
        onExited: (code, status) => {
            root.error = code !== 0 || status !== 0
            root.message = root.error ? (errors.text.trim() || "Could not update the login video.")
                : (output.text.trim() || "Login video updated.")
            root.choosing = false
            root.busy = false
        }
        onRunningChanged: if (!running && root.busy) {
            root.error = true
            root.message = "Could not start the login video helper."
            root.choosing = false
            root.busy = false
        }
    }
}
