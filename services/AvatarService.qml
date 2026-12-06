pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Keep the picker alive even if the Settings page is closed or a display is removed.
Singleton {
    id: root
    property bool selecting: false
    property string message: ""
    property bool error: false
    property int revision: 0
    readonly property string cacheHome: Quickshell.env("XDG_CACHE_HOME")
        || (Quickshell.env("HOME") + "/.cache")
    readonly property string imageUrl: "file://" + encodeURI(cacheHome + "/minimal/avatar.png")
        .replace(/#/g, "%23").replace(/\?/g, "%3F") + "?revision=" + revision

    function choose(): void {
        if (selecting) return
        message = ""
        error = false
        selecting = true
        picker.running = true
    }
    property Process picker: Process {
        command: [Quickshell.shellDir + "/scripts/avatarctl.sh", "choose"]
        stdout: StdioCollector { id: output }
        stderr: StdioCollector { id: errors }
        onExited: (code, status) => {
            root.error = code !== 0 || status !== 0
            root.message = root.error
                ? (errors.text.trim() || "Could not change the account picture.")
                : (output.text.trim() || "No picture selected.")
            if (!root.error && root.message !== "No picture selected.") root.revision++
            root.selecting = false
        }
        // FailedToStart has no exited signal.
        onRunningChanged: if (!running && root.selecting) {
            root.error = true
            root.message = "Could not start the account picture chooser."
            root.selecting = false
        }
    }
}
