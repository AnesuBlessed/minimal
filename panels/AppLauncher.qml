import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "../core"
import "LauncherSearch.js" as Search

PanelWindow {
    id: root
    visible: false
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    implicitWidth: Math.min(960, screen.width - 24)
    implicitHeight: Math.min(420, screen.height - 24)
    WlrLayershell.namespace: "minimal:launcher"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    HyprlandFocusGrab {
        windows: [root]
        active: root.visible
        onCleared: root.visible = false
    }
    readonly property string cache: Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache"
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    property var recent: []
    // Seed the first opening from Rofi's existing frequency order. Store
    // only a bounded list of desktop IDs for subsequent launches.
    FileView {
        id: oldHistory
        path: root.cache + "/rofi3.druncache"
        printErrors: false
        preload: false
        onLoaded: {
            if (root.recent.length) return
            root.recent = text().split("\n").map(s => s.replace(/^\d+\s+/, "")
                .replace(/\.desktop$/i, "")).filter(Boolean).slice(0, 32)
        }
    }
    readonly property var apps: Search.indexApps(DesktopEntries.applications.values, recent)
    readonly property var results: Search.search(apps, query.text)
    property int clients: 0
    FileView {
        id: history
        path: root.cache + "/minimal/launcher-recent"
        printErrors: false
        preload: true
        atomicWrites: true
        onLoadFailed: oldHistory.reload()
        onLoaded: root.recent = text().split("\n").filter(Boolean).slice(0, 32)
    }
    function launch(index: int): void {
        const row = results[index]
        if (!row || !row.app) return
        visible = false
        row.app.execute()
        recent = [row.key, ...recent.filter(id => id !== row.key)].slice(0, 32)
        history.setText(recent.join("\n") + "\n")
    }
    function toggle(): void {
        if (visible) { visible = false; return }
        const focused = Hyprland.focusedMonitor
        const output = Quickshell.screens.find(s => s.name === focused?.name)
        if (output) screen = output
        query.clear()
        list.currentIndex = 0
        list.positionViewAtBeginning()
        visible = true
        query.forceActiveFocus()
    }
    // Expose the fast path only while the index is available. The native
    // dispatcher can still start Rofi if this component failed to load.
    SocketServer {
        id: server
        path: root.runtime + "/minimal-launcher.sock"
        active: !!root.runtime && root.apps.length > 0
        handler: Component {
            Socket {
                parser: SplitParser {
                    onRead: line => {
                        if (line.trim() === "toggle") root.toggle()
                        if (++root.clients >= 64) Qt.callLater(root.recycle)
                    }
                }
            }
        }
    }
    function recycle(): void {
        clients = 0
        server.active = false
        server.active = Qt.binding(() => !!root.runtime && root.apps.length > 0)
    }
    onVisibleChanged: if (!visible) query.clear()
    Rectangle {
        anchors.fill: parent
        radius: 12
        color: Theme.surface
        border.color: Theme.hairline
        Rectangle {
            id: art
            x: 1; y: 1
            width: root.width >= 700 ? Math.floor(parent.width / 2) : parent.width - 2
            height: root.width >= 700 ? parent.height - 2 : 84
            color: Theme.surface
            radius: 11
            topRightRadius: root.width >= 700 ? 0 : 11
            bottomRightRadius: 0
            bottomLeftRadius: root.width >= 700 ? 11 : 0
            Image {
                anchors.fill: parent
                source: root.visible ? "file://" + root.cache + "/minimal/wall.launcher.png" : ""
                asynchronous: true
                cache: false
                fillMode: Image.PreserveAspectCrop
                opacity: 0.82
            }
            Rectangle {
                anchors.centerIn: parent
                width: parent.width - 48
                height: 50
                color: Theme.surface
                radius: 12
                border.color: Theme.primary
                TextInput {
                    id: query
                    anchors.fill: parent
                    anchors.margins: 14
                    focus: true
                    clip: true
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.surfaceText
                    font.pixelSize: 16
                    selectionColor: Theme.primary
                    selectedTextColor: Theme.primaryText
                    Accessible.name: "Search applications"
                    Text {
                        visible: !query.text && !query.preeditText
                        text: "Search applications"
                        color: Theme.surfaceVariantText
                        anchors.verticalCenter: parent.verticalCenter
                        font: query.font
                    }
                    onTextChanged: {
                        list.currentIndex = 0
                        list.positionViewAtBeginning()
                    }
                    Keys.onEscapePressed: root.visible = false
                    onAccepted: root.launch(list.currentIndex)
                    Keys.onDownPressed: list.incrementCurrentIndex()
                    Keys.onUpPressed: list.decrementCurrentIndex()
                    Keys.onTabPressed: list.incrementCurrentIndex()
                    Keys.onBacktabPressed: list.decrementCurrentIndex()
                }
            }
        }
        ListView {
            id: list
            anchors.left: root.width >= 700 ? art.right : parent.left
            anchors.right: parent.right
            anchors.top: root.width >= 700 ? parent.top : art.bottom
            anchors.bottom: parent.bottom
            anchors.margins: 18
            clip: true
            spacing: 2
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationWraps: true
            highlightMoveDuration: 0
            model: root.visible ? root.results : null
            Text {
                anchors.centerIn: parent
                visible: !list.count
                text: "No matching applications"
                color: Theme.surfaceVariantText
            }
            delegate: Rectangle {
                id: row
                required property int index
                required property var modelData
                width: list.width
                height: Math.max(38, Math.floor((list.height + 2) / 8) - 2)
                radius: 8
                color: ListView.isCurrentItem ? Theme.primary : hover.hovered ? Theme.fillHover : "transparent"
                Accessible.role: Accessible.Button
                Accessible.name: title.text
                Accessible.onPressAction: root.launch(index)
                Image {
                    id: iconImage
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    asynchronous: true
                    width: 28; height: 28
                    sourceSize: Qt.size(28, 28)
                    source: {
                        const icon = row.modelData.app?.icon || "application-x-executable"
                        return icon.startsWith("/") ? "file://" + icon : Quickshell.iconPath(icon, true) || ""
                    }
                }
                Text {
                    anchors.centerIn: iconImage
                    visible: iconImage.status === Image.Null || iconImage.status === Image.Error
                    text: title.text.slice(0, 1).toUpperCase()
                    color: title.color
                    font.bold: true
                }
                Text {
                    id: title
                    x: 54
                    width: parent.width - 66
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.app?.name || ""
                    textFormat: Text.PlainText
                    color: row.ListView.isCurrentItem ? Theme.primaryText : Theme.surfaceText
                    elide: Text.ElideRight
                    font.pixelSize: 15
                    font.weight: Font.Medium
                }
                HoverHandler { id: hover }
                TapHandler { onTapped: root.launch(row.index) }
            }
        }
    }
}
