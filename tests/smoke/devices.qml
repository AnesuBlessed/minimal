import QtQuick
import Quickshell

// Exercise signal delivery without changing a display or connecting
// hardware. The fallback gets equivalent lines from a private udevadm.
Scope {
    id: probe
    property bool listening: true
    property string mode: ""
    property int rounds: 0
    property int changes: 0
    property string usbActions: ""
    readonly property bool direct: !!brightness.listener && !!devices.listener

    DeviceWatch {
        id: brightness
        usb: false
        active: probe.listening
        onReceived: action => {
            if (action === "change")
                probe.changes++
        }
    }
    DeviceWatch {
        id: devices
        usb: true
        active: probe.listening
        onReceived: action => probe.usbActions += action
    }
    onDirectChanged: {
        if (direct) {
            brightness.listener.received("change")
            devices.listener.received("add")
            devices.listener.received("remove")
        }
    }
    readonly property bool complete: changes === 1 && usbActions === "addremove"
    onCompleteChanged: if (complete) Qt.callLater(stop)

    function stop(): void {
        mode = direct ? "native" : "udevadm"
        listening = false
    }
    // An external process reports exit asynchronously.
    readonly property bool stopped: !listening && !brightness.listener && !devices.listener
        && !brightness.fallback.running && !devices.fallback.running
    onStoppedChanged: {
        if (stopped)
            Qt.callLater(reopen)
    }
    function reopen(): void {
        if (!complete) {
            Qt.quit()
        } else if (++rounds === 2) {
            console.log("device events passed via", mode)
            Qt.quit()
        } else {
            changes = 0
            usbActions = ""
            listening = true
        }
    }
}
