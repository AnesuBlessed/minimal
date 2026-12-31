import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "../core"
import "../picker/images"
import "../components" as Components

PanelWindow {
    id: root
    visible: false
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    implicitWidth: Math.min(620, screen.width - 24)
    implicitHeight: Math.min(526, screen.height - 24)
    WlrLayershell.namespace: "minimal:clipboard"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    HyprlandFocusGrab {
        windows: [root]
        active: root.visible
        onCleared: root.visible = false
    }
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    property int clients: 0
    property var rows: []
    property var icons: ({})
    property int filter: 0
    property bool confirmClear: false
    property bool ready: false
    property string errorText: ""
    readonly property var results: {
        const needle = query.text.toLowerCase().trim()
        if (!needle && !filter) return rows
        const words = needle ? needle.split(/\s+/) : []
        return rows.filter(r => (!filter || filter === r.type)
            && words.every(word => r.search.includes(word)))
    }
    function toggle(): void {
        if (visible) { visible = false; return }
        const output = Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name)
        if (output) screen = output
        visible = true
        query.forceActiveFocus()
        refresh()
    }
    function refresh(): void {
        stopPreviews()
        ready = false
        errorText = ""
        // Reopening while a mutation finishes must read its final state.
        if (action.running) return
        if (reader.running) {
            reader.again = true
            return
        }
        reader.running = true
    }
    function act(code: int, index: int): void {
        if (action.running || !ready) return
        if (code === 11 && !confirmClear) {
            confirmClear = rows.length > 0
            return
        }
        confirmClear = false
        const row = results[index]
        if (code !== 11 && !row) return
        stopPreviews()
        errorText = ""
        action.targetId = code === 11 ? "" : row.id
        action.payload = code === 11 ? "" : (row.info ?? (row.id + "\t" + row.text))
        action.code = code
        action.running = true
    }
    onVisibleChanged: if (!visible) {
        stopPreviews()
        ready = false
        rows = []
        icons = ({})
        query.clear()
        filter = 0
        confirmClear = false
        reader.again = false
    }
    property bool deleting: false
    onResultsChanged: {
        if (!deleting) {
            list.currentIndex = results.length ? 0 : -1
            list.positionViewAtBeginning()
        }
        previewDelay.schedule()
        confirmClear = false
    }
    // Keep search data for this opening only. Coalesce fast scrolling and
    // decode only the image rows that intersect the settled viewport.
    property int generation: 0
    function stopPreviews(): void {
        generation++
        previewDelay.stop()
        previews.running = false
    }
    Timer {
        id: previewDelay
        interval: 70
        // Clearing the model on close also changes the results and scroll
        // position. Neither should restart a timer after stopPreviews().
        function schedule(): void {
            if (root.visible && reader.hasPreviews && root.results.length > 0
                    && (root.filter === 0 || root.filter === 3))
                restart()
            else
                stop()
        }
        onTriggered: {
            if (!root.visible || !root.ready || reader.running || previews.running || action.running) return
            const y = Math.max(0, list.contentY - list.originY)
            const stride = list.rowHeight + list.spacing
            const ids = []
            for (let i = Math.floor(y / stride); i < root.results.length && i * stride < y + list.height; i++) {
                const row = root.results[i]
                if (row.previewable && root.icons[row.id] === undefined) ids.push(row.id)
            }
            if (!ids.length) return
            previews.batch = root.generation
            previews.command = [Quickshell.shellDir + "/build/minimal-native", "clipboard-previews", ...ids]
            previews.running = true
        }
    }
    Process {
        id: previews
        property int batch: -1
        stdout: SplitParser {
            onRead: line => {
                if (!root.visible || previews.batch !== root.generation || !line) return
                const additions = JSON.parse(line).icons
                if (additions && Object.keys(additions).length) {
                    root.icons = Object.assign({}, root.icons, additions)
                    previewDelay.schedule()
                }
            }
        }
    }
    function helper(code: string): var {
        return ["env", "MINIMAL_CLIPBOARD_PANEL=1", "MINIMAL_CLIPBOARD_COMPACT=1",
                "ROFI_RETV=" + code,
                Quickshell.shellDir + "/build/minimal-native", "clipboard-mode"]
    }
    Process {
        id: reader
        property bool again: false
        property bool hasPreviews: false
        command: root.helper("")
        stdout: SplitParser {
            onRead: line => {
                if (!root.visible || reader.again || !line) return
                const data = JSON.parse(line)
                if (data.icons) root.icons = data.icons
                if (data.rows) {
                    let foundPreview = false
                    const nextRows = data.rows.map(r => {
                        if (r.previewable) foundPreview = true
                        r.type = r.image ? 3 : /^https?:\/\//i.test(r.text) ? 2 : 1
                        r.search = r.text.toLowerCase()
                        return r
                    })
                    reader.hasPreviews = foundPreview
                    root.rows = nextRows
                    root.ready = true
                }
            }
        }
        onExited: code => {
            if (again) {
                again = false
                Qt.callLater(() => { if (root.visible) root.refresh() })
            } else if (code && root.visible) root.errorText = "History unavailable"
            else if (root.visible) previewDelay.schedule()
        }
    }
    Process {
        id: action
        property int code: 0
        property string payload: ""
        property string targetId: ""
        command: root.helper(String(code))
        stdinEnabled: true
        onStarted: {
            write(payload + "\n")
            payload = ""
        }
        onExited: status => {
            if (!root.visible) return
            if (!root.ready) {
                root.refresh()
                return
            }
            if (status) {
                root.errorText = "Couldn’t update clipboard"
                previewDelay.schedule()
            } else if (code === 1) {
                root.visible = false
            } else if (code === 11) {
                root.rows = []
                root.icons = ({})
            } else {
                // Commit only after cliphist succeeds. The user may have
                // changed filters or moved the selection in the meantime.
                const index = list.currentIndex
                const removed = root.results.findIndex(r => r.id === targetId)
                root.deleting = true
                root.rows = root.rows.filter(r => r.id !== targetId)
                root.deleting = false
                const next = removed >= 0 && removed < index ? index - 1 : index
                list.currentIndex = Math.min(next, root.results.length - 1)
                if (list.currentIndex >= 0) list.positionViewAtIndex(list.currentIndex, ListView.Contain)
            }
        }
    }
    SocketServer {
        id: server
        path: root.runtime + "/minimal-clipboard.sock"
        active: ShellActions.socketsReady && !!root.runtime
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
        server.active = Qt.binding(() => ShellActions.socketsReady && !!root.runtime)
    }
    component Chip: Rectangle {
        id: chip
        required property string label
        property bool selected: false
        property bool danger: false
        signal clicked()
        width: caption.implicitWidth + 24
        height: 30
        radius: Math.round(15 * Config.appearance.cornerScale)
        color: selected ? Theme.fillHover : hover.hovered ? Theme.fillSubtle : "transparent"
        Text {
            font.family: Typefaces.softMedium
            id: caption
            anchors.centerIn: parent
            text: chip.label
            color: chip.danger ? Theme.error : chip.selected ? Theme.surfaceText : Theme.surfaceVariantText
            font.pixelSize: 13
            font.weight: Font.Medium
        }
        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }
    Components.Surface {
        anchors.fill: parent
        border.width: Config.island.borderEnabled ? Config.island.borderThickness : 0
        Text {
            font.family: Typefaces.headingSemiBold
            id: title
            x: 22; y: 17
            text: "Clipboard"
            color: Theme.surfaceText
            font.pixelSize: 22
            font.weight: Font.DemiBold
        }
        Text {
            font.family: Typefaces.soft
            anchors.left: title.right
            anchors.leftMargin: 10
            anchors.verticalCenter: title.verticalCenter
            text: root.ready ? root.results.length : ""
            color: Theme.surfaceVariantText
            font.pixelSize: 15
        }
        Chip {
            anchors.right: parent.right
            anchors.rightMargin: 18
            y: 16
            visible: !!root.rows.length
            label: root.confirmClear ? "Confirm clear" : "Clear all"
            danger: root.confirmClear
            onClicked: root.act(11, -1)
        }
        Row {
            id: tabs
            x: 18; y: 57
            spacing: 6
            Repeater {
                model: ["All", "Text", "Links", "Images"]
                Chip {
                    required property string modelData
                    required property int index
                    label: modelData
                    selected: root.filter === index
                    onClicked: root.filter = index
                }
            }
        }
        TextInput {
            id: query
            font.family: Typefaces.soft
            anchors.left: tabs.right
            anchors.right: parent.right
            anchors.leftMargin: 18
            anchors.rightMargin: 20
            anchors.verticalCenter: tabs.verticalCenter
            focus: true
            color: Theme.surfaceText
            font.pixelSize: 14
            clip: true
            cursorVisible: activeFocus && !!text
            Accessible.name: "Filter clipboard"
            Text {
                visible: !query.text && !query.preeditText
                text: "Type to filter"
                color: Theme.surfaceVariantText
                font: query.font
            }
            Keys.onEscapePressed: {
                if (root.confirmClear) root.confirmClear = false
                else root.visible = false
            }
            Keys.onDownPressed: list.incrementCurrentIndex()
            Keys.onUpPressed: list.decrementCurrentIndex()
            Keys.onTabPressed: root.filter = (root.filter + 1) % 4
            Keys.onBacktabPressed: root.filter = (root.filter + 3) % 4
            Keys.onDeletePressed: event => {
                if (event.isAutoRepeat && event.modifiers & Qt.ShiftModifier) return
                if (!(event.modifiers & Qt.ShiftModifier)) { event.accepted = false; return }
                root.act(event.modifiers & Qt.ControlModifier ? 11 : 10, list.currentIndex)
            }
            Keys.onPressed: event => {
                if (event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) event.accepted = true
            }
            onAccepted: root.act(root.confirmClear ? 11 : 1, list.currentIndex)
        }
        ListView {
            id: list
            readonly property int rowHeight: 60
            onContentYChanged: if (root.visible) previewDelay.schedule()
            reuseItems: true
            x: 12; y: 100
            width: parent.width - 24
            height: parent.height - 146
            clip: true
            spacing: 4
            // A numeric model lets the visible delegates survive filtering.
            model: root.results.length
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationWraps: true
            highlightMoveDuration: 0
            Text {
                font.family: Typefaces.soft
                anchors.centerIn: parent
                visible: !list.count && (root.ready || !!root.errorText)
                text: root.errorText || (root.rows.length ? "No matching clips" : "Copy text or an image to get started")
                color: Theme.surfaceVariantText
                font.pixelSize: 15
            }
            delegate: Rectangle {
                id: row
                required property int index
                readonly property var clipRow: root.results[index] ?? { id: "", type: 0, text: "" }
                readonly property bool selected: ListView.isCurrentItem
                width: list.width
                height: list.rowHeight
                radius: Math.round(12 * Config.appearance.cornerScale)
                color: selected ? Qt.alpha(Theme.primary, 0.11) : over.hovered ? Theme.fillSubtle : "transparent"
                border.color: selected ? Qt.alpha(Theme.primary, 0.26) : "transparent"
                HoverHandler { id: over }
                Rectangle {
                    x: 10; y: 10
                    width: 40; height: 40
                    radius: Theme.radiusLarge
                    color: Theme.fillSubtle
                    Text {
                        font.family: Typefaces.soft
                        anchors.centerIn: parent
                        visible: thumbnail.status !== Image.Ready
                        text: ["", "Aa", "↗", "▧"][row.clipRow.type]
                        color: Theme.primary
                        font.pixelSize: 18
                    }
                    Image {
                        id: thumbnail
                        anchors.fill: parent
                        // Previews are generated at a 96 px edge for a 40 px
                        // frame; decode only what the frame can show.
                        sourceSize.width: Math.ceil(width * Math.max(1, Screen.devicePixelRatio || 1))
                        sourceSize.height: Math.ceil(height * Math.max(1, Screen.devicePixelRatio || 1))
                        asynchronous: true
                        cache: false
                        source: root.icons[row.clipRow.id]
                            ? ManagedImages.url(root.icons[row.clipRow.id], 0) : ""
                    }
                }
                Text {
                    font.family: Typefaces.soft
                    x: 62; y: 9
                    text: ["", "Text", "Link", "Image"][row.clipRow.type]
                    color: row.selected ? Theme.primary : Theme.surfaceVariantText
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
                Text {
                    font.family: Typefaces.soft
                    x: 62; y: 29
                    width: parent.width - 116
                    text: row.clipRow.text
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    color: Theme.surfaceText
                    font.pixelSize: 15
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.act(1, row.index)
                }
                Chip {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    visible: over.hovered || row.selected
                    label: "×"
                    Accessible.name: "Delete clip"
                    onClicked: root.act(10, row.index)
                }
            }
        }
        Text {
            font.family: Typefaces.soft
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 15
            color: root.errorText || root.confirmClear ? Theme.error : Theme.surfaceVariantText
            text: root.errorText || (root.confirmClear ? "Clear all history?   Enter to confirm    Esc to cancel"
                : "↑ ↓  Select       Enter  Copy       Tab  Filter       Shift + Del  Remove       Esc  Close")
            font.pixelSize: 12
        }
    }
}
