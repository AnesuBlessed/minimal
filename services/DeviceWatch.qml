import QtQml
import Quickshell
import Quickshell.Io

// The filter belongs to the service that consumes its events. Keep a
// udevadm fallback for older builds and failed subscriptions.
QtObject {
    id: root
    required property bool usb
    required property bool active
    signal received(string action)
    property QtObject listener: null

    function update(): void {
        if (!active) {
            if (listener) {
                listener.destroy()
                listener = null
            }
            fallback.running = false
            return
        }
        if (listener || fallback.running)
            return
        const repo = Quickshell.env("MINIMAL_ROOT") || String(Quickshell.shellDir)
        const file = repo + "/native/Listener.qml"
        const component = Qt.createComponent("file://" + file.split("/").map(encodeURIComponent).join("/"))
        if (component && component.status === Component.Ready) {
            const native = component.createObject(root)
            if (native && native.listen(usb)) {
                listener = native
                return
            }
            if (native)
                native.destroy()
        }
        fallback.running = true
    }
    Component.onCompleted: Qt.callLater(update)
    onActiveChanged: Qt.callLater(update)
    property Connections events: Connections {
        target: root.listener
        function onReceived(action): void { if (root.active) root.received(action) }
    }
    property Process fallback: Process {
        command: root.usb
            ? ["udevadm", "monitor", "--udev", "--subsystem-match=usb/usb_device"]
            : ["udevadm", "monitor", "--kernel", "--subsystem-match=backlight"]
        stdout: SplitParser {
            onRead: line => {
                if (!root.active)
                    return
                if (!root.usb) {
                    if (line.includes(" change "))
                        root.received("change")
                    return
                }
                const match = /^UDEV\s+\[[^\]]*\]\s+(add|remove)\s/.exec(line)
                if (match)
                    root.received(match[1])
            }
        }
    }
}
