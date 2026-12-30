import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../components"
import "../core"
import "DisplayModel.js" as DisplayModel

// The helper owns the preview and its detached rollback watchdog. A QML timer
// is only for the visible countdown; closing or crashing this page is safe.
Rectangle {
    id: root
    property bool active: false
    property bool initialized: false
    // Exact alignment and coordinates live under Settings › Advanced.
    property bool showAdvanced: false
    readonly property bool selectedOutputEditable: display !== null && !display.mirrored
    readonly property bool canArrange: selectedOutputEditable && placementTargets.length > 0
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
    property int secondsLeft: 0
    property string queuedDecision: ""
    property string queuedToken: ""
    readonly property bool deciding: queuedDecision !== "" || (inFlight && operation !== "status")
    function decide(action: string): void {
        if (!previewing || deciding || !preview.token || (action === "keep" && secondsLeft <= 0)) return
        if (process.running || inFlight) {
            queuedDecision = action
            queuedToken = preview.token
            return
        }
        run(action, [preview.token])
    }
    function finishDecision(): void {
        const action = queuedDecision
        queuedDecision = ""
        if (action && previewing && preview.token === queuedToken) decide(action)
        queuedToken = ""
    }
    function tick(): void {
        secondsLeft = previewing ? Math.max(0, Math.ceil(Number(preview.deadline) - Date.now() / 1000)) : 0
    }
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
        const ordinaryPreview = ["preview", "preview-mode", "preview-transform",
            "preview-place", "preview-position", "preview-profile", "preview-auto"]
            .includes(action)
        if (ordinaryPreview && display?.mirrored) {
            message = "This display is mirroring " + display.mirrored
                + ". Stop mirroring before changing its scale, mode, orientation, or position."
            return
        }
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
        if (!selectedOutputEditable || !snapshotValid || previewing || !placementAnchor
                || !["left", "right", "above", "below"].includes(side)) return
        run("preview-place", [display.name, placementAnchor, side, placementAlignment])
    }
    function startMode(): void {
        if (!selectedOutputEditable || !snapshotValid || previewing || !stagedModeDetails
                || DisplayModel.isCurrentMode(stagedModeDetails, display)) return
        run("preview-mode", [display.name, stagedMode])
    }
    function startRotation(quarterTurn: int): void {
        if (!selectedOutputEditable || !snapshotValid || previewing) return
        const transform = DisplayModel.rotationTransform(display.transform, quarterTurn)
        if (transform < 0 || transform === display.transform) return
        run("preview-transform", [display.name, String(transform)])
    }
    function startScale(value: string): void {
        if (!selectedOutputEditable || !snapshotValid || previewing) return
        run("preview", [display.name, value])
    }
    onActiveChanged: if (initialized && active) refresh()
    Component.onCompleted: {
        initialized = true
        if (active) refresh()
    }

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
                    root.tick()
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
            if (root.queuedDecision) {
                root.refreshAfter = false
                Qt.callLater(root.finishDecision)
            } else if (root.refreshAfter) {
                root.refreshAfter = false
                Qt.callLater(root.refresh)
            }
        }
        onRunningChanged: {
            if (!running && root.inFlight) Qt.callLater(() => {
                if (process.running || !root.inFlight) return
                root.inFlight = false
                root.message = "Could not start the display control helper."
                if (root.queuedDecision) root.finishDecision()
            })
        }
    }
    // The helper owns the deadline. The visible text only changes once a
    // second, so there is no reason to wake four times a second. Updating it
    // must never take the same process slot as Keep or Revert.
    Timer {
        interval: 1000
        repeat: true
        running: root.active && root.previewing && root.secondsLeft > 0
        onTriggered: {
            root.tick()
            if (!root.secondsLeft && !root.deciding) root.refresh()
        }
    }

    implicitHeight: body.implicitHeight + Theme.space3 * 2
    radius: Theme.radiusMedium
    color: Theme.fillSubtle
    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: Theme.hairline
    ColumnLayout {
        id: body
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: Theme.space2
        Text {
            text: "Display settings"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: root.display ? root.display.name
                    + (root.display.description ? " · " + root.display.description : "")
                : "Select a display to adjust"
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Text {
            visible: root.message.length > 0
            Layout.fillWidth: true
            text: root.message
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Text {
            visible: !!root.display?.mirrored
            Layout.fillWidth: true
            text: "This display is mirroring " + (root.display?.mirrored || "")
                + ". Stop mirroring before changing its scale, mode, orientation, or position."
            color: Theme.warning
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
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
                    enabled: root.active && root.selectedOutputEditable && root.snapshotValid
                        && !root.previewing && !root.inFlight && !selected
                    opacity: enabled || selected ? 1 : 0.45
                    color: selected ? Theme.fillSelected
                        : scaleHover.hovered || activeFocus ? Theme.fillHover
                        : Theme.fillSubtle
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    activeFocusOnTab: enabled
                    Accessible.role: Accessible.Button
                    Accessible.name: "Preview scale " + modelData + " times"
                    Text { anchors.centerIn: parent; text: modelData + "×"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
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
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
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
                    enabled: root.active && root.selectedOutputEditable && root.snapshotValid
                        && !root.previewing && !root.inFlight && !selected && target >= 0
                    opacity: enabled || selected ? 1 : 0.45
                    color: selected ? Theme.fillSelected
                        : rotationHover.hovered || activeFocus ? Theme.fillHover
                        : Theme.fillSubtle
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    activeFocusOnTab: enabled
                    Accessible.role: Accessible.Button
                    Accessible.name: "Preview orientation " + (modelData * 90) + " degrees"
                    Text { anchors.centerIn: parent; text: modelData * 90 + "°"; color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
                    HoverHandler { id: rotationHover }
                    TapHandler { onTapped: { rotationChoice.forceActiveFocus(); root.startRotation(modelData) } }
                    Keys.onReturnPressed: root.startRotation(modelData)
                    Keys.onEnterPressed: root.startRotation(modelData)
                    Keys.onSpacePressed: root.startRotation(modelData)
                }
            }
        }
        Text {
            visible: root.canArrange
            text: "Arrange displays"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(12, false)
            font.weight: Font.DemiBold
        }
        Text {
            visible: root.canArrange
            Layout.fillWidth: true
            text: root.showAdvanced
                ? "Choose a reference and edge alignment, then preview a direction. "
                    + "Start means top or left; end means bottom or right."
                : "Choose a reference display, then preview a direction."
            textFormat: Text.PlainText
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Flow {
            visible: root.canArrange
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
                        ? Theme.fillSelected
                        : anchorHover.hovered || activeFocus ? Theme.fillHover
                        : Theme.fillSubtle
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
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
                        font.family: Typefaces.headingSemiBold
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.6
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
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
            visible: root.canArrange && root.showAdvanced
            text: "Edge alignment"
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
        Flow {
            visible: root.canArrange && root.showAdvanced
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
                    color: selected ? Theme.fillSelected
                        : alignmentHover.hovered || activeFocus ? Theme.fillHover
                        : Theme.fillSubtle
                    border.width: 1
                    border.color: activeFocus ? Theme.primary : Theme.hairline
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
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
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
            visible: root.canArrange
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
            visible: root.canArrange && root.showAdvanced
            Layout.fillWidth: true
            text: "Exact logical coordinates"
            wrapMode: Text.WordWrap; color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily; font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
        Flow {
            visible: root.canArrange && root.showAdvanced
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
            text: "8-bit modes only"
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: root.modes.length > 0 ? Math.min(132, root.modes.length * 33 + 2) : 40
            radius: Theme.radiusSmall
            color: Theme.fillSubtle
            border.width: 1
            border.color: modeList.activeFocus ? Theme.primary : Theme.hairline
            clip: true
            Text {
                anchors.centerIn: parent
                visible: root.modes.length === 0
                text: root.display ? "No modes reported by Hyprland" : "Select a display"
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            }
            ListView {
                id: modeList
                anchors.fill: parent
                anchors.margins: 1
                model: root.modes
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                activeFocusOnTab: root.modes.length > 0

                WheelScrollHandler { scrollArea: modeList; stepSize: 40 }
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
                        ? Theme.fillSelected
                        : modeHover.hovered ? Theme.fillHover : "transparent"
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
                            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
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
                enabled: root.active && root.selectedOutputEditable && root.snapshotValid
                    && root.display.modeFormatSupported && !root.previewing && !root.inFlight
                    && root.stagedModeDetails !== null
                    && !DisplayModel.isCurrentMode(root.stagedModeDetails, root.display)
                onActivated: root.startMode()
            }
        }
        Text {
            Layout.fillWidth: true
            text: "Unconfirmed previews revert after 20 seconds. Gaps, overlaps, and fractional pixels are blocked."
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
        color: Theme.fillSubtle
        border.width: 1; border.color: coordinateField.activeFocus ? Theme.primary : Theme.hairline
        Text {
            anchors.left: parent.left; anchors.leftMargin: Theme.space2; anchors.verticalCenter: parent.verticalCenter
            text: coordinate.label; color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily; font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
        TextInput {
            id: coordinateField
            anchors.left: parent.left; anchors.leftMargin: 25; anchors.right: parent.right; anchors.rightMargin: Theme.space2
            anchors.verticalCenter: parent.verticalCenter
            text: coordinate.value; selectByMouse: true
            validator: IntValidator { bottom: -100000; top: 100000 }
            color: Theme.surfaceText; font.family: Config.appearance.fontFamily
            font.features: { "tnum": 1 }
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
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
            ? Theme.fillSelected : Theme.fillSelected
        border.width: 1
        border.color: activeFocus ? Theme.primary : Theme.hairline
        activeFocusOnTab: enabled
        Accessible.role: Accessible.Button
        Accessible.name: accessibilityName || label
        Text { id: labelText; anchors.centerIn: parent; text: action.label
            color: Theme.surfaceText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
        HoverHandler { id: actionHover }
        TapHandler { onTapped: { action.forceActiveFocus(); action.activated() } }
        Keys.onReturnPressed: action.activated()
        Keys.onEnterPressed: action.activated()
        Keys.onSpacePressed: action.activated()
    }
}
