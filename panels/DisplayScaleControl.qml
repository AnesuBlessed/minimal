import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../core"

// The helper owns the preview and its detached rollback watchdog. A QML timer
// is only for the visible countdown; closing or crashing this page is safe.
Rectangle {
    id: root
    property bool active: false
    property var display: null
    property bool snapshotValid: true
    property var preview: ({ state: "idle" })
    property string message: ""
    property string response: ""
    property string errorOutput: ""
    property string operation: ""
    property bool inFlight: false
    property bool refreshAfter: false
    readonly property bool previewing: preview.state === "preview"
    readonly property string helperPath: Quickshell.shellDir + "/scripts/displayctl.sh"
    signal displayRefreshRequested()

    function run(action: string, args: var): void {
        if (process.running || inFlight) {
            if (action === "status") refreshAfter = true
            return
        }
        if (action !== "status") message = ""
        operation = action
        response = ""
        errorOutput = ""
        inFlight = true
        process.command = [helperPath, action].concat(args || [])
        process.running = true
    }
    function refresh(): void { if (active) run("status", []) }
    function startScale(value: string): void {
        if (!display || !snapshotValid || previewing) return
        run("preview", [display.name, value])
    }
    onActiveChanged: if (active) refresh()
    Component.onCompleted: if (active) refresh()

    Process {
        id: process
        stdout: StdioCollector { onStreamFinished: root.response = text }
        stderr: StdioCollector { onStreamFinished: root.errorOutput = text.trim() }
        onExited: code => {
            root.inFlight = false
            const finished = root.operation
            if (code === 0) {
                try {
                    const result = JSON.parse(root.response)
                    if (result.state !== "idle" && result.state !== "preview")
                        throw new Error("unexpected state")
                    const wasPreviewing = root.previewing
                    root.preview = result
                    if (result.message) root.message = result.message
                    if (finished === "status" && wasPreviewing && result.state === "idle") {
                        root.message = "Preview ended. Check the current display scale."
                        root.displayRefreshRequested()
                    }
                } catch (error) {
                    root.message = "Could not read display control status."
                }
            } else {
                root.message = root.errorOutput || "Display control failed."
                // Failure can still leave the independent watchdog armed.
                if (finished !== "status") root.refreshAfter = true
            }
            if (finished !== "status") root.displayRefreshRequested()
            if (root.refreshAfter) {
                root.refreshAfter = false
                Qt.callLater(root.refresh)
            }
        }
        onRunningChanged: {
            if (!running && root.inFlight) {
                root.inFlight = false
                root.message = "Could not start the display control helper."
            }
        }
    }
    Timer {
        interval: 1000
        repeat: true
        running: root.active && root.previewing
        onTriggered: root.refresh()
    }

    implicitHeight: body.implicitHeight + Theme.space3 * 2
    radius: Theme.radiusLarge
    color: Qt.alpha(Theme.surfaceContainer, 0.8)
    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: Qt.alpha(Theme.outlineVariant, 0.48)
    ColumnLayout {
        id: body
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: Theme.space2
        Text {
            text: "Display scale"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(14, false)
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: root.display ? "Preview a scale for " + root.display.name
                + ". Changes last for this session only."
                : "Select an active display above to preview its scale."
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
            wrapMode: Text.WordWrap
        }
        Flow {
            Layout.fillWidth: true
            implicitHeight: childrenRect.height
            spacing: Theme.space1
            Repeater {
                model: ["1", "1.25", "1.5", "1.75", "2"]
                delegate: Rectangle {
                    id: scaleChoice
                    required property string modelData
                    readonly property bool selected: root.display
                        && Math.abs(root.display.scale - Number(modelData)) < 0.001
                    width: 62
                    height: 32
                    radius: Theme.radiusSmall
                    enabled: root.active && root.display !== null && root.snapshotValid
                        && !root.previewing && !root.inFlight && !selected
                    opacity: enabled || selected ? 1 : 0.45
                    color: selected ? Qt.alpha(Theme.primaryContainer, 0.85)
                        : scaleHover.hovered || activeFocus ? Theme.surfaceContainerHigh
                        : Qt.alpha(Theme.surfaceContainerHigh, 0.45)
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    activeFocusOnTab: enabled
                    Accessible.role: Accessible.Button
                    Accessible.name: "Preview scale " + modelData + " times"
                    Text { anchors.centerIn: parent; text: modelData + "×"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(10, false) }
                    HoverHandler { id: scaleHover }
                    TapHandler { onTapped: { scaleChoice.forceActiveFocus(); root.startScale(modelData) } }
                    Keys.onReturnPressed: root.startScale(modelData)
                    Keys.onEnterPressed: root.startScale(modelData)
                    Keys.onSpacePressed: root.startScale(modelData)
                }
            }
        }
        Rectangle {
            Layout.fillWidth: true
            visible: root.previewing
            implicitHeight: previewBody.implicitHeight + Theme.space2 * 2
            radius: Theme.radiusMedium
            color: Qt.alpha(Theme.warning, 0.12)
            border.width: 1
            border.color: Qt.alpha(Theme.warning, 0.5)
            ColumnLayout {
                id: previewBody
                anchors.fill: parent
                anchors.margins: Theme.space2
                spacing: Theme.space2
                Text {
                    Layout.fillWidth: true
                    text: "Keep " + (root.preview.name || "display") + " at "
                        + root.preview.scale + "×? Reverts in " + root.preview.seconds + " s."
                    textFormat: Text.PlainText
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                    wrapMode: Text.WordWrap
                }
                RowLayout {
                    Layout.fillWidth: true
                    Item { Layout.fillWidth: true }
                    ActionButton {
                        label: "Revert"
                        enabled: !root.inFlight
                        onActivated: root.run("revert", [])
                    }
                    ActionButton {
                        label: "Keep for session"
                        enabled: !root.inFlight && Number(root.preview.seconds) > 0
                        onActivated: root.run("keep", [])
                    }
                }
            }
        }
        Text {
            Layout.fillWidth: true
            text: "An unconfirmed preview is reverted after 20 seconds, unless another display change supersedes it. "
                + "Some scales are unavailable if they create gaps, overlaps, or fractional logical pixels."
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(9, false)
            wrapMode: Text.WordWrap
        }
        Text {
            visible: root.message.length > 0
            Layout.fillWidth: true
            text: root.message
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
            wrapMode: Text.WordWrap
        }
    }

    component ActionButton: Rectangle {
        id: action
        property string label: ""
        signal activated()
        implicitWidth: labelText.implicitWidth + Theme.space3 * 2
        implicitHeight: 30
        radius: Theme.radiusSmall
        opacity: enabled ? 1 : 0.45
        color: actionHover.hovered || activeFocus
            ? Qt.alpha(Theme.primaryContainer, 0.95) : Qt.alpha(Theme.primaryContainer, 0.6)
        border.width: activeFocus ? 1 : 0
        border.color: Theme.primary
        activeFocusOnTab: enabled
        Accessible.role: Accessible.Button
        Accessible.name: label
        Text { id: labelText; anchors.centerIn: parent; text: action.label
            color: Theme.surfaceText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false) }
        HoverHandler { id: actionHover }
        TapHandler { onTapped: { action.forceActiveFocus(); action.activated() } }
        Keys.onReturnPressed: action.activated()
        Keys.onEnterPressed: action.activated()
        Keys.onSpacePressed: action.activated()
    }
}
