import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import "../core"
import "../services"
import "DisplayModel.js" as DisplayModel

// Output topology and Island routing. Display edits are owned separately by
// DisplayScaleControl and its independently guarded session-only helper.
ColumnLayout {
    id: root
    property bool active: false
    property var displays: []
    property string selectedName: ""
    property string response: ""
    property string errorMessage: ""
    property bool loaded: false
    property bool pendingRefresh: false
    property bool inFlight: false
    property bool previewing: false
    property bool controllerBusy: false
    property var placementCandidate: null
    signal placementRequested(string outputName, string anchor, string side, string alignment)
    onSelectedNameChanged: placementCandidate = null
    function stagePlacement(name: string, x: real, y: real): void {
        if (!active || errorMessage || inFlight || previewing || controllerBusy) return
        selectedName = name
        placementCandidate = DisplayModel.nearestPlacement(displays, name, x, y)
    }
    readonly property bool routingRelevant: displays.length > 1
        || !HyprlandService.primaryPreferenceAvailable
    readonly property var layoutBounds: DisplayModel.bounds(displays)
    readonly property var selected: displays.find(display => display.name === selectedName) || null
    spacing: Theme.space2

    function refresh(): void {
        if (!active) return
        if (query.running) { pendingRefresh = true; return }
        response = ""
        inFlight = true
        query.running = true
    }
    function acceptResponse(raw: string): void {
        try {
            const next = DisplayModel.read(raw)
            placementCandidate = null
            displays = next
            if (!next.some(display => display.name === selectedName))
                selectedName = next.length ? next[0].name : ""
            errorMessage = ""
            loaded = true
        } catch (error) {
            errorMessage = "Could not read the display layout. Try Refresh."
        }
    }
    onActiveChanged: if (active) refresh()
    Component.onCompleted: if (active) refresh()

    Process {
        id: query
        command: ["hyprctl", "-j", "monitors"]
        stdout: StdioCollector { onStreamFinished: root.response = text }
        onExited: code => {
            root.inFlight = false
            if (code === 0) root.acceptResponse(root.response)
            else root.errorMessage = "Hyprland display information is unavailable. Try Refresh."
            if (root.pendingRefresh) {
                root.pendingRefresh = false
                Qt.callLater(root.refresh)
            }
        }
        // Quickshell reports a missing executable via runningChanged, not exited.
        onRunningChanged: {
            if (!running && root.inFlight) {
                root.inFlight = false
                root.pendingRefresh = false
                root.errorMessage = "Could not start hyprctl. Try Refresh."
            }
        }
    }
    Connections {
        target: HyprlandService
        function onTopologyChanged(): void { if (root.active) refreshDebounce.restart() }
    }
    Timer { id: refreshDebounce; interval: 200; onTriggered: root.refresh() }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: overviewBody.implicitHeight + Theme.space3 * 2
        radius: Theme.radiusMedium
        color: Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Theme.hairline
        ColumnLayout {
            id: overviewBody
            anchors.fill: parent
            anchors.margins: Theme.space3
            spacing: Theme.space2
            RowLayout {
                Layout.fillWidth: true
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: "Display overview"
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
                        font.weight: Font.DemiBold
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "Select or drag a display tile, then preview."
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        wrapMode: Text.WordWrap
                    }
                }
                Rectangle {
                    id: refreshButton
                    Layout.preferredWidth: 72
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: refreshHover.hovered || activeFocus
                        ? Theme.fillHover : Theme.fillSubtle
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Refresh display overview"
                    Text { anchors.centerIn: parent; text: "Refresh"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
                    HoverHandler { id: refreshHover }
                    TapHandler { onTapped: { refreshButton.forceActiveFocus(); root.refresh() } }
                    Keys.onReturnPressed: root.refresh()
                    Keys.onEnterPressed: root.refresh()
                    Keys.onSpacePressed: root.refresh()
                }
            }

            Rectangle {
                id: canvas
                Layout.fillWidth: true
                Layout.preferredHeight: 146
                radius: Theme.radiusMedium
                color: Theme.fillSubtle
                border.width: 1
                border.color: Theme.hairline
                clip: true
                readonly property real fit: Math.min(Math.max(1, width - 28) / root.layoutBounds.width,
                    Math.max(1, height - 28) / root.layoutBounds.height)
                readonly property real originX: (width - root.layoutBounds.width * fit) / 2
                readonly property real originY: (height - root.layoutBounds.height * fit) / 2
                Text {
                    anchors.centerIn: parent
                    visible: root.displays.length === 0
                    text: root.errorMessage || (root.loaded ? "No active displays with usable geometry" : "Loading displays…")
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                }
                Repeater {
                    model: root.displays
                    delegate: Rectangle {
                        id: screenTile
                        required property var modelData
                        property real dragX: 0
                        property real dragY: 0
                        x: canvas.originX + (modelData.x - root.layoutBounds.x) * canvas.fit + dragX
                        y: canvas.originY + (modelData.y - root.layoutBounds.y) * canvas.fit + dragY
                        width: modelData.logicalWidth * canvas.fit
                        height: modelData.logicalHeight * canvas.fit
                        radius: Theme.radiusSmall
                        color: modelData.name === root.selectedName
                            ? Theme.fillSelected
                            : Theme.fillSubtle
                        border.width: modelData.name === root.selectedName ? 2 : 1
                        border.color: modelData.name === root.selectedName ? Theme.primary
                            : Qt.alpha(Theme.outlineVariant, 0.8)
                        z: tileDrag.active ? 3 : modelData.name === root.selectedName ? 1 : 0
                        clip: true
                        Accessible.role: Accessible.Button
                        Accessible.name: "Select display " + modelData.name
                        Text {
                            anchors.centerIn: parent
                            width: Math.max(0, parent.width - 8)
                            visible: parent.width >= 38 && parent.height >= 22
                            text: modelData.name
                            textFormat: Text.PlainText
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            color: Theme.surfaceText
                            font.family: Typefaces.headingSemiBold
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.6
                            font.pixelSize: Config.island.expandedPixelSize(9, false)
                        }
                        TapHandler { onTapped: root.selectedName = modelData.name }
                        DragHandler {
                            id: tileDrag
                            target: null
                            enabled: root.active && !root.errorMessage && !root.inFlight
                                && !root.previewing && !root.controllerBusy && root.displays.length > 1
                            onTranslationChanged: if (active) {
                                // target:null reports scene-space movement; convert it
                                // into canvas coordinates when the Island is scaled.
                                const origin = canvas.mapFromItem(null, 0, 0)
                                const moved = canvas.mapFromItem(null, activeTranslation.x, activeTranslation.y)
                                screenTile.dragX = moved.x - origin.x
                                screenTile.dragY = moved.y - origin.y
                            }
                            onActiveChanged: {
                                if (active) {
                                    root.selectedName = modelData.name
                                    root.placementCandidate = null
                                } else {
                                    const dx = screenTile.dragX, dy = screenTile.dragY
                                    screenTile.dragX = 0; screenTile.dragY = 0
                                    if ((dx !== 0 || dy !== 0) && canvas.fit > 0)
                                        root.stagePlacement(modelData.name,
                                            modelData.x + dx / canvas.fit, modelData.y + dy / canvas.fit)
                                }
                            }
                        }
                    }
                }
            }

            RowLayout {
                visible: root.placementCandidate !== null
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: root.placementCandidate
                        ? "Suggested: " + root.placementCandidate.name + " " + root.placementCandidate.side
                            + " " + root.placementCandidate.anchor + " · " + root.placementCandidate.alignment
                        : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                }
                Rectangle {
                    id: previewPlacement
                    Layout.preferredWidth: 70
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: previewPlacementHover.hovered || activeFocus ? Theme.fillHover : Theme.fillSubtle
                    enabled: root.active && !root.previewing && !root.controllerBusy && !root.inFlight && !root.errorMessage
                    opacity: enabled ? 1 : 0.45
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    activeFocusOnTab: visible && enabled
                    Accessible.role: Accessible.Button
                    Accessible.name: "Preview suggested display placement"
                    Accessible.onPressAction: activate()
                    Text { anchors.centerIn: parent; text: "Preview"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
                    function activate(): void {
                        if (!enabled || !root.placementCandidate) return
                        const candidate = root.placementCandidate
                        root.placementCandidate = null
                        root.placementRequested(candidate.name, candidate.anchor, candidate.side, candidate.alignment)
                    }
                    HoverHandler { id: previewPlacementHover }
                    TapHandler { onTapped: { previewPlacement.forceActiveFocus(); previewPlacement.activate() } }
                    Keys.onReturnPressed: activate()
                    Keys.onEnterPressed: activate()
                    Keys.onSpacePressed: activate()
                }
                Rectangle {
                    id: cancelPlacement
                    Layout.preferredWidth: 60
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSmall
                    color: cancelPlacementHover.hovered || activeFocus ? Theme.fillHover : Theme.fillSubtle
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    activeFocusOnTab: visible
                    Accessible.role: Accessible.Button
                    Accessible.name: "Cancel suggested display placement"
                    Accessible.onPressAction: root.placementCandidate = null
                    Text { anchors.centerIn: parent; text: "Cancel"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
                    HoverHandler { id: cancelPlacementHover }
                    TapHandler { onTapped: root.placementCandidate = null }
                    Keys.onReturnPressed: root.placementCandidate = null
                    Keys.onEnterPressed: root.placementCandidate = null
                    Keys.onSpacePressed: root.placementCandidate = null
                }
            }
            Text {
                visible: root.errorMessage.length > 0 && root.displays.length > 0
                Layout.fillWidth: true
                text: root.errorMessage + " Showing the last successful result."
                color: Theme.error
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                wrapMode: Text.WordWrap
            }
            // A list is always available, including for overlapping mirrored
            // displays and tiny map tiles, and supports keyboard selection.
            Repeater {
                model: root.displays
                delegate: Rectangle {
                    id: displayRow
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: 38
                    radius: Theme.radiusSmall
                    color: modelData.name === root.selectedName
                        ? Theme.fillSelected
                        : displayHover.hovered ? Theme.fillHover : "transparent"
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Inspect display " + modelData.name
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space2
                        anchors.rightMargin: Theme.space2
                        Text {
                            text: modelData.name
                            textFormat: Text.PlainText
                            color: Theme.surfaceText
                            font.family: Typefaces.headingSemiBold
                            font.letterSpacing: 0.6
                            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                            font.weight: Font.DemiBold
                        }
                        Text {
                            Layout.fillWidth: true
                            text: modelData.width + " × " + modelData.height
                                + (modelData.refreshRate ? " · " + Math.round(modelData.refreshRate * 100) / 100 + " Hz" : "")
                            color: Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                            horizontalAlignment: Text.AlignRight
                            elide: Text.ElideRight
                        }
                    }
                    HoverHandler { id: displayHover }
                    TapHandler { onTapped: { displayRow.forceActiveFocus(); root.selectedName = modelData.name } }
                    Keys.onReturnPressed: root.selectedName = modelData.name
                    Keys.onEnterPressed: root.selectedName = modelData.name
                    Keys.onSpacePressed: root.selectedName = modelData.name
                }
            }
            Text {
                visible: root.selected !== null
                Layout.fillWidth: true
                text: root.selected ? (root.selected.description ? root.selected.description + "\n" : "")
                    + "Scale " + root.selected.scale + "× · " + DisplayModel.orientation(root.selected.transform)
                    + " · Position " + root.selected.x + ", " + root.selected.y
                    + (root.selected.mirrored ? " · Mirrors " + root.selected.mirrored : "") : ""
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
            }
            // Island routing only matters once there is a choice of display.
            Text {
                visible: root.routingRelevant
                Layout.fillWidth: true
                text: !HyprlandService.primaryPreferenceAvailable
                    ? Config.displays.primaryMonitor + " disconnected · using " + HyprlandService.primaryMonitorName
                    : Config.displays.primaryMonitor === "auto"
                        ? "Automatic primary · " + (HyprlandService.primaryMonitorName || "none")
                        : "Minimal primary · " + HyprlandService.primaryMonitorName
                textFormat: Text.PlainText
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                wrapMode: Text.WordWrap
            }
            RowLayout {
                visible: root.routingRelevant
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: "Routes primary-only surfaces here. Desktop layout is unchanged."
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                    wrapMode: Text.WordWrap
                }
                Rectangle {
                    id: automaticButton
                    Layout.preferredWidth: 80
                    Layout.preferredHeight: 30
                    visible: Config.displays.primaryMonitor !== "auto"
                    radius: Theme.radiusSmall
                    color: automaticHover.hovered || activeFocus
                        ? Theme.fillHover : Theme.fillSubtle
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    activeFocusOnTab: visible
                    Accessible.role: Accessible.Button
                    Accessible.name: "Choose primary display automatically"
                    Text { anchors.centerIn: parent; text: "Automatic"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
                    HoverHandler { id: automaticHover }
                    function activate(): void {
                        Qt.callLater(() => HyprlandService.setPrimaryMonitor("auto"))
                    }
                    TapHandler { onTapped: { automaticButton.forceActiveFocus(); automaticButton.activate() } }
                    Keys.onReturnPressed: automaticButton.activate()
                    Keys.onEnterPressed: automaticButton.activate()
                    Keys.onSpacePressed: automaticButton.activate()
                }
                Rectangle {
                    id: primaryButton
                    Layout.preferredWidth: 120
                    Layout.preferredHeight: 30
                    visible: root.selected !== null && root.selectedName !== Config.displays.primaryMonitor
                    enabled: root.errorMessage.length === 0
                        && /^[A-Za-z0-9._:-]+$/.test(root.selectedName)
                    opacity: enabled ? 1 : 0.5
                    radius: Theme.radiusSmall
                    color: primaryHover.hovered || activeFocus
                        ? Theme.fillHover
                        : Theme.fillSubtle
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    activeFocusOnTab: visible
                    Accessible.role: Accessible.Button
                    Accessible.name: "Use " + root.selectedName + " as Minimal's primary display"
                    function activate(): void {
                        if (!root.selected || !primaryButton.enabled) return
                        const name = root.selectedName
                        Qt.callLater(() => HyprlandService.setPrimaryMonitor(name))
                    }
                    Text { anchors.centerIn: parent; text: "Use for Island"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
                    HoverHandler { id: primaryHover }
                    TapHandler { onTapped: { primaryButton.forceActiveFocus(); primaryButton.activate() } }
                    Keys.onReturnPressed: primaryButton.activate()
                    Keys.onEnterPressed: primaryButton.activate()
                    Keys.onSpacePressed: primaryButton.activate()
                }
            }
        }
    }
}
