import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../core"
import "DisplayModel.js" as DisplayModel

// The helper owns the preview and its detached rollback watchdog. A QML timer
// is only for the visible countdown; closing or crashing this page is safe.
Rectangle {
    id: root
    property bool active: false
    property var display: null
    property var displays: []
    property string placementAnchor: ""
    property string placementAlignment: "center"
    property string coordinateDisplay: ""
    property string coordinateX: "0"
    property string coordinateY: "0"
    property var observedPosition: null
    readonly property var placementTargets: (displays || []).filter(item =>
        item && item.name && item.name !== display?.name)
    property bool snapshotValid: true
    property var preview: ({ state: "idle" })
    property string message: ""
    property string response: ""
    property string errorOutput: ""
    property string operation: ""
    property bool inFlight: false
    property bool refreshAfter: false
    property string stagedMode: ""
    property string stagedDisplayName: ""
    readonly property var modes: display?.availableModes || []
    readonly property var stagedModeDetails: modes.find(mode => mode.value === stagedMode) || null
    readonly property bool previewing: preview.state === "preview"
    readonly property string previewDescription: preview.kind === "mode" ? String(preview.mode || "")
        : preview.kind === "transform" ? DisplayModel.orientation(Number(preview.transform))
        : preview.kind === "position" ? "position " + preview.x + ", " + preview.y
        : preview.kind === "profile" ? "saved settings"
        : preview.kind === "special-disable" ? "disable display"
        : preview.kind === "special-mirror" ? "mirror display"
        : preview.kind === "special-restore" ? "restore extended display"
        : String(preview.scale) + "×"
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
    function syncMode(): void {
        if (!display) { stagedDisplayName = ""; stagedMode = ""; return }
        const entries = display.availableModes || []
        const valid = entries.some(mode => mode.value === stagedMode)
        if (stagedDisplayName !== display.name || !valid) {
            stagedDisplayName = display.name
            const current = entries.find(mode => DisplayModel.isCurrentMode(mode, display))
            stagedMode = current ? current.value : (entries[0]?.value || "")
        }
    }
    function syncPlacementAnchor(): void {
        const targets = (displays || []).filter(item => item && item.name
            && item.name !== display?.name)
        if (!targets.some(item => item.name === placementAnchor))
            placementAnchor = targets.length ? targets[0].name : ""
    }
    onDisplayChanged: {
        syncMode(); syncPlacementAnchor()
        if (display && (coordinateDisplay !== display.name || !observedPosition
                || observedPosition.x !== display.x || observedPosition.y !== display.y)) {
            coordinateDisplay = display.name
            coordinateX = String(display.x); coordinateY = String(display.y)
            observedPosition = { x: display.x, y: display.y }
        } else if (!display) { coordinateDisplay = ""; observedPosition = null }
    }
    onDisplaysChanged: syncPlacementAnchor()
    function startPlacement(side: string): void {
        if (!display || !snapshotValid || previewing || !placementAnchor
                || !["left", "right", "above", "below"].includes(side)) return
        run("preview-place", [display.name, placementAnchor, side, placementAlignment])
    }
    function startMode(): void {
        if (!display || !snapshotValid || previewing || !stagedModeDetails
                || DisplayModel.isCurrentMode(stagedModeDetails, display)) return
        run("preview-mode", [display.name, stagedMode])
    }
    function startRotation(quarterTurn: int): void {
        if (!display || !snapshotValid || previewing) return
        const transform = DisplayModel.rotationTransform(display.transform, quarterTurn)
        if (transform < 0 || transform === display.transform) return
        run("preview-transform", [display.name, String(transform)])
    }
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
                        root.message = "Preview ended. Check the current display settings."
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
            text: "Display settings"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(14, false)
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: root.display ? "Preview changes for " + root.display.name
                + ". Kept changes can be saved when automatic restore is enabled."
                : "Select an active display above to preview changes."
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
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
        Text {
            text: "Scale"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(12, false)
            font.weight: Font.DemiBold
        }
        Flow {
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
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
        Text {
            text: "Orientation"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(12, false)
            font.weight: Font.DemiBold
        }
        Text {
            visible: root.display && root.display.transform >= 4
            Layout.fillWidth: true
            text: "This display is flipped; rotation keeps that flip."
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
            wrapMode: Text.WordWrap
        }
        Flow {
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.space1
            Repeater {
                model: [0, 1, 2, 3]
                delegate: Rectangle {
                    id: rotationChoice
                    required property int modelData
                    readonly property int target: root.display
                        ? DisplayModel.rotationTransform(root.display.transform, modelData) : -1
                    readonly property bool selected: root.display && target === root.display.transform
                    width: 62
                    height: 32
                    radius: Theme.radiusSmall
                    enabled: root.active && root.display !== null && root.snapshotValid
                        && !root.previewing && !root.inFlight && !selected && target >= 0
                    opacity: enabled || selected ? 1 : 0.45
                    color: selected ? Qt.alpha(Theme.primaryContainer, 0.85)
                        : rotationHover.hovered || activeFocus ? Theme.surfaceContainerHigh
                        : Qt.alpha(Theme.surfaceContainerHigh, 0.45)
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    activeFocusOnTab: enabled
                    Accessible.role: Accessible.Button
                    Accessible.name: "Preview orientation " + (modelData * 90) + " degrees"
                    Text { anchors.centerIn: parent; text: modelData * 90 + "°"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(10, false) }
                    HoverHandler { id: rotationHover }
                    TapHandler { onTapped: { rotationChoice.forceActiveFocus(); root.startRotation(modelData) } }
                    Keys.onReturnPressed: root.startRotation(modelData)
                    Keys.onEnterPressed: root.startRotation(modelData)
                    Keys.onSpacePressed: root.startRotation(modelData)
                }
            }
        }
        Text {
            text: "Arrange displays"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(12, false)
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: !root.display ? "Select a display above to arrange it."
                : root.placementTargets.length === 0 ? "Connect another active display to arrange them."
                : "Choose a reference and edge alignment, then preview a direction. "
                    + "Start means top or left; end means bottom or right."
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
            wrapMode: Text.WordWrap
        }
        Flow {
            visible: root.display !== null && root.placementTargets.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.space1
            Repeater {
                model: root.placementTargets
                delegate: Rectangle {
                    id: anchorChoice
                    required property var modelData
                    width: Math.min(160, Math.max(70, anchorLabel.implicitWidth + Theme.space3 * 2))
                    height: 30
                    radius: Theme.radiusSmall
                    enabled: root.active && root.snapshotValid && !root.previewing && !root.inFlight
                    opacity: enabled ? 1 : 0.45
                    color: modelData.name === root.placementAnchor
                        ? Qt.alpha(Theme.primaryContainer, 0.85)
                        : anchorHover.hovered || activeFocus ? Theme.surfaceContainerHigh
                        : Qt.alpha(Theme.surfaceContainerHigh, 0.45)
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    activeFocusOnTab: enabled
                    Accessible.role: Accessible.Button
                    Accessible.name: "Use " + modelData.name + " as reference display"
                    Text {
                        id: anchorLabel
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space2
                        anchors.rightMargin: Theme.space2
                        text: modelData.name
                        textFormat: Text.PlainText
                        color: Theme.surfaceText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Config.island.expandedPixelSize(10, false)
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                    }
                    HoverHandler { id: anchorHover }
                    TapHandler { onTapped: { anchorChoice.forceActiveFocus(); root.placementAnchor = modelData.name } }
                    Keys.onReturnPressed: root.placementAnchor = modelData.name
                    Keys.onEnterPressed: root.placementAnchor = modelData.name
                    Keys.onSpacePressed: root.placementAnchor = modelData.name
                }
            }
        }
        Text {
            visible: root.display !== null && root.placementTargets.length > 0
            text: "Edge alignment"
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
        Flow {
            visible: root.display !== null && root.placementTargets.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.space1
            Repeater {
                model: [
                    { value: "start", label: "Start" },
                    { value: "center", label: "Center" },
                    { value: "end", label: "End" }
                ]
                delegate: Rectangle {
                    id: alignmentChoice
                    required property var modelData
                    readonly property bool selected: modelData.value === root.placementAlignment
                    width: alignmentLabel.implicitWidth + Theme.space3 * 2
                    height: 30
                    radius: Theme.radiusSmall
                    enabled: root.active && root.snapshotValid && !root.previewing && !root.inFlight
                    opacity: enabled ? 1 : 0.45
                    color: selected ? Qt.alpha(Theme.primaryContainer, 0.85)
                        : alignmentHover.hovered || activeFocus ? Theme.surfaceContainerHigh
                        : Qt.alpha(Theme.surfaceContainerHigh, 0.45)
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    activeFocusOnTab: enabled
                    Accessible.role: Accessible.RadioButton
                    Accessible.name: modelData.label + " edge alignment"
                    Accessible.checked: selected
                    Text {
                        id: alignmentLabel
                        anchors.centerIn: parent
                        text: modelData.label
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(10, false)
                    }
                    HoverHandler { id: alignmentHover }
                    TapHandler { onTapped: { alignmentChoice.forceActiveFocus(); root.placementAlignment = modelData.value } }
                    Keys.onReturnPressed: root.placementAlignment = modelData.value
                    Keys.onEnterPressed: root.placementAlignment = modelData.value
                    Keys.onSpacePressed: root.placementAlignment = modelData.value
                }
            }
        }
        Flow {
            visible: root.display !== null && root.placementTargets.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.space1
            Repeater {
                model: [
                    { side: "left", label: "Left of" },
                    { side: "right", label: "Right of" },
                    { side: "above", label: "Above" },
                    { side: "below", label: "Below" }
                ]
                delegate: ActionButton {
                    required property var modelData
                    label: modelData.label
                    accessibilityName: "Place " + (root.display?.name || "display")
                        + " " + modelData.label + " " + root.placementAnchor
                        + ", aligned " + root.placementAlignment
                    enabled: root.active && root.snapshotValid && !root.previewing
                        && !root.inFlight && root.placementAnchor.length > 0
                    onActivated: root.startPlacement(modelData.side)
                }
            }
        }
        Text {
            visible: root.display !== null && root.placementTargets.length > 0
            Layout.fillWidth: true
            text: "Or enter exact logical coordinates; displays must remain connected without overlap."
            wrapMode: Text.WordWrap; color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily; font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
        Flow {
            visible: root.display !== null && root.placementTargets.length > 0
            Layout.fillWidth: true; Layout.preferredHeight: childrenRect.height; spacing: Theme.space1
            CoordinateInput { label: "X"; value: root.coordinateX; onEdited: value => root.coordinateX = value }
            CoordinateInput { label: "Y"; value: root.coordinateY; onEdited: value => root.coordinateY = value }
            ActionButton {
                label: "Preview position"
                enabled: root.active && root.snapshotValid && !root.previewing && !root.inFlight
                    && /^-?(0|[1-9][0-9]{0,5})$/.test(root.coordinateX)
                    && /^-?(0|[1-9][0-9]{0,5})$/.test(root.coordinateY)
                    && Math.abs(Number(root.coordinateX)) <= 100000 && Math.abs(Number(root.coordinateY)) <= 100000
                onActivated: root.run("preview-position", [root.display.name, root.coordinateX, root.coordinateY])
            }
        }
        Text {
            text: "Resolution & refresh rate"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(12, false)
            font.weight: Font.DemiBold
        }
        Text {
            visible: root.display && !root.display.modeFormatSupported
            Layout.fillWidth: true
            text: "Mode previews require a reported 8-bit output format to avoid changing color depth."
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
            wrapMode: Text.WordWrap
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: root.modes.length > 0 ? Math.min(132, root.modes.length * 33 + 2) : 40
            radius: Theme.radiusSmall
            color: Qt.alpha(Theme.surfaceContainerLow, 0.7)
            border.width: 1
            border.color: modeList.activeFocus ? Theme.primary : Qt.alpha(Theme.outlineVariant, 0.4)
            clip: true
            Text {
                anchors.centerIn: parent
                visible: root.modes.length === 0
                text: root.display ? "No modes reported by Hyprland" : "Select a display"
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(10, false)
            }
            ListView {
                id: modeList
                anchors.fill: parent
                anchors.margins: 1
                model: root.modes
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                activeFocusOnTab: root.modes.length > 0
                Accessible.role: Accessible.List
                Accessible.name: "Available display modes. Use arrow keys to select."
                currentIndex: root.modes.findIndex(mode => mode.value === root.stagedMode)
                Keys.onUpPressed: {
                    if (currentIndex > 0) root.stagedMode = root.modes[currentIndex - 1].value
                }
                Keys.onDownPressed: {
                    if (currentIndex < root.modes.length - 1)
                        root.stagedMode = root.modes[currentIndex + 1].value
                }
                delegate: Rectangle {
                    id: modeRow
                    required property var modelData
                    required property int index
                    width: ListView.view.width
                    height: 33
                    radius: Theme.radiusSmall
                    color: modelData.value === root.stagedMode
                        ? Qt.alpha(Theme.primaryContainer, 0.72)
                        : modeHover.hovered ? Theme.surfaceContainerHigh : "transparent"
                    Accessible.role: Accessible.ListItem
                    Accessible.name: modelData.label
                        + (DisplayModel.isCurrentMode(modelData, root.display) ? ", current" : "")
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space2
                        anchors.rightMargin: Theme.space2
                        Text {
                            Layout.fillWidth: true
                            text: modelData.label
                            color: Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(10, false)
                            elide: Text.ElideRight
                        }
                        Text {
                            text: DisplayModel.isCurrentMode(modelData, root.display) ? "Current" : ""
                            color: Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(9, false)
                        }
                    }
                    HoverHandler { id: modeHover }
                    TapHandler { onTapped: { root.stagedMode = modelData.value; modeList.forceActiveFocus() } }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: root.modes.length > 4 ? "Scroll or use arrow keys for more modes" : "Choose a mode, then preview it"
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(9, false)
                wrapMode: Text.WordWrap
            }
            ActionButton {
                label: "Preview mode"
                enabled: root.active && root.display !== null && root.snapshotValid
                    && root.display.modeFormatSupported && !root.previewing && !root.inFlight
                    && root.stagedModeDetails !== null
                    && !DisplayModel.isCurrentMode(root.stagedModeDetails, root.display)
                onActivated: root.startMode()
            }
        }
        Text {
            Layout.fillWidth: true
            text: "An unconfirmed preview is reverted after 20 seconds, unless another display change supersedes it. "
                + "Some choices are unavailable if they create gaps, overlaps, or fractional logical pixels."
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(9, false)
            wrapMode: Text.WordWrap
        }
    }

    component CoordinateInput: Rectangle {
        id: coordinate
        property string label: ""
        property string value: "0"
        signal edited(string value)
        width: 104; height: 30; radius: Theme.radiusSmall
        color: Qt.alpha(Theme.surfaceContainerLow, 0.7)
        border.width: 1; border.color: coordinateField.activeFocus ? Theme.primary : Qt.alpha(Theme.outlineVariant, 0.5)
        Text {
            anchors.left: parent.left; anchors.leftMargin: Theme.space2; anchors.verticalCenter: parent.verticalCenter
            text: coordinate.label; color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily; font.pixelSize: Config.island.expandedPixelSize(10, false)
        }
        TextInput {
            id: coordinateField
            anchors.left: parent.left; anchors.leftMargin: 25; anchors.right: parent.right; anchors.rightMargin: Theme.space2
            anchors.verticalCenter: parent.verticalCenter
            text: coordinate.value; selectByMouse: true
            validator: IntValidator { bottom: -100000; top: 100000 }
            color: Theme.surfaceText; font.family: Config.appearance.monoFontFamily
            font.pixelSize: Config.island.expandedPixelSize(10, false)
            Accessible.name: coordinate.label + " display position"
            onTextEdited: coordinate.edited(text)
        }
    }

    component ActionButton: Rectangle {
        id: action
        property string label: ""
        property string accessibilityName: ""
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
        Accessible.name: accessibilityName || label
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
