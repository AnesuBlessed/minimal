import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "../core"
import "../picker/images"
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
    // Panel corners follow the Island's Corner Style, like the Theme radii.
    readonly property int panelRadius: Math.round(
        12 * Config.appearance.cornerScale)
    // A known fallback keeps incomplete icon themes from logging a lookup
    // failure on every search. The row draws its own initial on a miss.
    readonly property string iconFallback: Quickshell.shellDir + "/assets/empty-icon.svg"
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
    // Quickshell announces each desktop entry separately during discovery.
    // Take one snapshot per event-loop turn so the expensive field joins and
    // sort run once per batch. Reading each entry in the catalog binding also
    // keeps in-place changes (name, keywords, visibility) live.
    property var entries: []
    function syncEntries(): void {
        entries = Array.from(DesktopEntries.applications.values)
    }
    Component.onCompleted: Qt.callLater(syncEntries)
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged(): void { Qt.callLater(root.syncEntries) }
    }
    readonly property var catalog: Search.catalog(entries)
    readonly property var apps: Search.order(catalog, recent)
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
        active: ShellActions.socketsReady && !!root.runtime && root.apps.length > 0
        handler: Component {
            Socket {
                id: peer
                parser: SplitParser {
                    onRead: line => {
                        peer.connected = false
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
        server.active = Qt.binding(() => ShellActions.socketsReady && !!root.runtime && root.apps.length > 0)
    }
    onVisibleChanged: if (!visible) query.clear()
    Rectangle {
        anchors.fill: parent
        radius: root.panelRadius
        color: Theme.surface
        border.color: Theme.hairline
        Rectangle {
            id: art
            x: 1; y: 1
            width: root.width >= 700 ? Math.floor(parent.width / 2) : parent.width - 2
            height: root.width >= 700 ? parent.height - 2 : 84
            color: Theme.surface
            radius: root.panelRadius - 1
            topRightRadius: root.width >= 700 ? 0 : root.panelRadius - 1
            bottomRightRadius: 0
            bottomLeftRadius: root.width >= 700 ? root.panelRadius - 1 : 0
            Image {
                anchors.fill: parent
                source: root.visible ? ManagedImages.url(root.cache + "/minimal/wall.launcher.png", 0) : ""
                // Decode at the pane's physical size, not the crop's native
                // size: the banner is generated per monitor, and the pane is
                // at most half the launcher.
                sourceSize.width: Math.ceil(width * Math.max(1, Screen.devicePixelRatio || 1))
                sourceSize.height: Math.ceil(height * Math.max(1, Screen.devicePixelRatio || 1))
                asynchronous: true
                cache: false
                fillMode: Image.PreserveAspectCrop
                opacity: 0.82
            }
            // Opacity preserves keyboard focus for type-to-filter without
            // painting a field or caret over the wallpaper.
            TextInput {
                font.family: Typefaces.soft
                id: query
                width: 1
                height: 1
                opacity: 0
                focus: true
                // Qt re-enables the caret on focus. Even behind a transparent
                // input its blink submits a new buffer twice a second.
                onCursorVisibleChanged: if (cursorVisible) cursorVisible = false
                Accessible.name: "Search applications"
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
            reuseItems: true
            // Prefetch a single row past each edge. An entire extra page of
            // offscreen lookups can delay the visible icons on a cold theme.
            readonly property int rowHeight: Math.max(38, Math.floor((height + spacing) / 8) - spacing)
            cacheBuffer: rowHeight + spacing
            // The layer starts at zero size. Populating the list before its
            // margins fit starts a long, invisible scroll correction. A count
            // model also lets delegates survive each change of search terms.
            model: root.visible && width > 0 && height > 0 ? root.results.length : 0
            Text {
                font.family: Typefaces.soft
                anchors.centerIn: parent
                visible: !list.count
                text: "No matching applications"
                color: Theme.surfaceVariantText
            }
            delegate: Rectangle {
                id: row
                required property int index
                readonly property var entry: root.results[index]?.app
                width: list.width
                height: list.rowHeight
                radius: Theme.radiusMedium
                color: ListView.isCurrentItem ? Theme.primary : hover.hovered ? Theme.fillHover : "transparent"
                Accessible.role: Accessible.Button
                Accessible.name: title.text
                Accessible.onPressAction: root.launch(index)
                Image {
                    id: iconImage
                    readonly property string iconName: row.entry?.icon || "application-x-executable"
                    readonly property bool localIcon: iconName.startsWith("/")
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    asynchronous: true
                    width: 28; height: 28
                    sourceSize: Qt.size(28, 28)
                    // Let the image worker do the first theme lookup. Checking
                    // in source blocks the first frame on a cold icon theme.
                    source: localIcon ? "file://" + iconName.split("/").map(encodeURIComponent).join("/")
                        : Quickshell.iconPath(iconName, root.iconFallback)
                    // The provider returns a ready image even on a miss.
                    // Check the warmed theme before replacing the initial.
                    visible: status === Image.Ready && (localIcon || Quickshell.hasThemeIcon(iconName))
                }
                Text {
                    font.family: Typefaces.soft
                    anchors.centerIn: iconImage
                    visible: !iconImage.visible
                    text: title.text.slice(0, 1).toUpperCase()
                    color: title.color
                    font.bold: true
                }
                Text {
                    font.family: Typefaces.softMedium
                    id: title
                    x: 54
                    width: parent.width - 66
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.entry?.name || ""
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
