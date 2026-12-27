pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    signal controlCenterToggleRequested()
    signal controlCenterOpenRequested()
    signal controlCenterCloseRequested()
    signal notificationsToggleRequested()
    signal notificationsOpenRequested()
    signal notificationsCloseRequested()
    signal captureOpenRequested()
    signal captureCloseRequested()
    signal sessionToggleRequested()
    signal sessionOpenRequested()
    signal sessionCloseRequested()
    signal settingsOpenRequested(string section)
    signal settingsCloseRequested()
    signal insightOpenRequested(string page)
    signal insightCloseRequested()
    signal pickerToggleRequested()
    signal pickerOpenRequested()
    signal pickerCloseRequested()
    // `minimal-native ctl capture <action> [output]` (the capture keys).
    signal captureRequested(string action, string output)


    property IpcHandler controlCenterIpc: IpcHandler {
        target: "control-center"

        function toggle(): string {
            root.controlCenterToggleRequested()
            return "CONTROL_CENTER_TOGGLE_SUCCESS"
        }

        function open(): string {
            root.controlCenterOpenRequested()
            return "CONTROL_CENTER_OPEN_SUCCESS"
        }

        function close(): string {
            root.controlCenterCloseRequested()
            return "CONTROL_CENTER_CLOSE_SUCCESS"
        }
    }

    property IpcHandler notificationsIpc: IpcHandler {
        target: "notifications"

        function toggle(): string {
            root.notificationsToggleRequested()
            return "NOTIFICATIONS_TOGGLE_SUCCESS"
        }

        function open(): string {
            root.notificationsOpenRequested()
            return "NOTIFICATIONS_OPEN_SUCCESS"
        }

        function close(): string {
            root.notificationsCloseRequested()
            return "NOTIFICATIONS_CLOSE_SUCCESS"
        }
    }

    property IpcHandler capturePageIpc: IpcHandler {
        target: "capture-page"

        function open(): string {
            root.captureOpenRequested()
            return "CAPTURE_PAGE_OPEN_SUCCESS"
        }
        function close(): string {
            root.captureCloseRequested()
            return "CAPTURE_PAGE_CLOSE_SUCCESS"
        }
    }

    property IpcHandler sessionPageIpc: IpcHandler {
        target: "session-page"

        function open(): string {
            root.sessionOpenRequested()
            return "SESSION_PAGE_OPEN_SUCCESS"
        }

        function close(): string {
            root.sessionCloseRequested()
            return "SESSION_PAGE_CLOSE_SUCCESS"
        }

        function toggle(): string {
            root.sessionToggleRequested()
            return "SESSION_PAGE_TOGGLE_SUCCESS"
        }
    }

    property IpcHandler settingsPageIpc: IpcHandler {
        target: "settings"

        function open(): string {
            root.settingsOpenRequested("appearance")
            return "SETTINGS_OPEN_SUCCESS"
        }

        function appearance(): string {
            root.settingsOpenRequested("appearance")
            return "SETTINGS_APPEARANCE_OPEN_SUCCESS"
        }

        function account(): string {
            root.settingsOpenRequested("account")
            return "SETTINGS_ACCOUNT_OPEN_SUCCESS"
        }

        function integrations(): string {
            root.settingsOpenRequested("integrations")
            return "SETTINGS_INTEGRATIONS_OPEN_SUCCESS"
        }

        function island(): string {
            root.settingsOpenRequested("island")
            return "SETTINGS_ISLAND_OPEN_SUCCESS"
        }

        function idle(): string {
            root.settingsOpenRequested("idle")
            return "SETTINGS_IDLE_OPEN_SUCCESS"
        }

        function apps(): string {
            root.settingsOpenRequested("apps")
            return "SETTINGS_APPS_OPEN_SUCCESS"
        }

        function displays(): string {
            root.settingsOpenRequested("displays")
            return "SETTINGS_DISPLAYS_OPEN_SUCCESS"
        }

        function notifications(): string {
            root.settingsOpenRequested("notifications")
            return "SETTINGS_NOTIFICATIONS_OPEN_SUCCESS"
        }

        function media(): string {
            root.settingsOpenRequested("media")
            return "SETTINGS_MEDIA_OPEN_SUCCESS"
        }

        function wallpaper(): string {
            root.settingsOpenRequested("wallpaper")
            return "SETTINGS_WALLPAPER_OPEN_SUCCESS"
        }

        function dashboard(): string {
            root.settingsOpenRequested("dashboard")
            return "SETTINGS_DASHBOARD_OPEN_SUCCESS"
        }

        function shortcuts(): string {
            root.settingsOpenRequested("shortcuts")
            return "SETTINGS_SHORTCUTS_OPEN_SUCCESS"
        }

        function close(): string {
            root.settingsCloseRequested()
            return "SETTINGS_CLOSE_SUCCESS"
        }
    }

    property IpcHandler insightsIpc: IpcHandler {
        target: "insights"

        function dashboard(): string {
            root.insightOpenRequested("overview")
            return "DASHBOARD_OPEN_SUCCESS"
        }

        function close(): string {
            root.insightCloseRequested()
            return "INSIGHTS_CLOSE_SUCCESS"
        }

        function weather(): string {
            root.insightOpenRequested("weather")
            return "WEATHER_OPEN_SUCCESS"
        }

        function calendar(): string {
            root.insightOpenRequested("calendar")
            return "CALENDAR_OPEN_SUCCESS"
        }

        function media(): string {
            root.insightOpenRequested("media-center")
            return "MEDIA_OPEN_SUCCESS"
        }

        function system(): string {
            root.insightOpenRequested("system")
            return "SYSTEM_OPEN_SUCCESS"
        }

        function battery(): string {
            root.insightOpenRequested("battery")
            return "BATTERY_OPEN_SUCCESS"
        }

        function wallpaper(): string {
            // Wallpapers are chosen exclusively in the picker.
            root.pickerOpenRequested()
            return "WALLPAPER_PICKER_OPEN_SUCCESS"
        }
    }

    // The wallpaper picker (picker/PickerHost.qml) lives in this process.
    property IpcHandler pickerIpc: IpcHandler {
        target: "picker"

        function toggle(): string {
            root.pickerToggleRequested()
            return "PICKER_TOGGLE_SUCCESS"
        }

        function open(): string {
            root.pickerOpenRequested()
            return "PICKER_OPEN_SUCCESS"
        }

        function close(): string {
            root.pickerCloseRequested()
            return "PICKER_CLOSE_SUCCESS"
        }
    }

    // `minimal-native ctl toggle picker` (Super+W) writes one line here instead of
    // starting `quickshell ipc`, which is a whole process start on the
    // keybind's hot path. $XDG_RUNTIME_DIR is private to the user; without
    // it the socket stays off and minimal-native ctl starts the standalone picker.
    readonly property string controlSocketPath: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR")
        return runtime ? runtime + "/minimal-shell.sock" : ""
    }
    // During hot reload the previous SocketServers unlink their paths as
    // they are destroyed. Bind the replacement sockets on the next frame,
    // after the old generation has released all three paths.
    property bool socketsReady: false
    property Timer socketStart: Timer {
        interval: 1
        running: true
        onTriggered: root.socketsReady = true
    }
    property int controlConnections: 0

    function handleControlLine(line: string): void {
        const command = String(line).trim()
        if (command === "picker toggle")
            root.pickerToggleRequested()
        else if (command === "picker open")
            root.pickerOpenRequested()
        else if (command === "picker close")
            root.pickerCloseRequested()
        else if (/^capture (region|record|annotate|ocr|screen|all)( (save|copy|both))?$/.test(command)) {
            const words = command.split(" ")
            root.captureRequested(words[1], words[2] || "")
        }
        else if (command.startsWith("notify clipboard\t")) {
            const fields = command.split("\t")
            if (fields.length >= 3)
                NotificationService.showClipboard(fields.slice(2).join("\t"), fields[1])
        }
        else if (command !== "")
            console.warn("Minimal: unknown control command:", command)
    }

    // Quickshell keeps every handler Socket until the server stops, so
    // restart it now and then rather than grow by one object per keypress.
    function recycleControlSocket(): void {
        if (root.controlConnections < 64)
            return
        root.controlConnections = 0
        root.controlSocket.active = false
        root.controlSocket.active = Qt.binding(() => root.socketsReady && root.controlSocketPath !== "")
    }

    property SocketServer controlSocket: SocketServer {
        path: root.controlSocketPath
        active: root.socketsReady && root.controlSocketPath !== ""
        handler: Component {
            Socket {
                id: peer
                parser: SplitParser {
                    onRead: line => {
                        peer.connected = false
                        root.controlConnections += 1
                        root.handleControlLine(line)
                        Qt.callLater(root.recycleControlSocket)
                    }
                }
            }
        }
    }

}
