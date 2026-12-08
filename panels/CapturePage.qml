import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../components"
import "../core"
import "../services"

// Capture, Quiet style. Top to bottom:
//   header      title and one notice line; on the right the latest capture
//               (thumbnail, open, copy, folder)
//   screenshot  four picture tiles, each a small drawing of what it takes
//   options     what happens after a screenshot, and an optional delay; a
//               delayed shot counts down in the resting Island (tap cancels)
//   recording   one bar: target, system audio and Start. While recording the
//               bar turns into the live timer with a Stop button.
Item {
    id: root

    property var monitor
    property string screenshotOutputMode: CaptureService.clipboardAvailable
        ? "both" : "save"
    property string recordingTarget: "monitor"
    property bool includeSystemAudio: true
    property int delaySeconds: 0
    readonly property string monitorName: monitor?.name || ""
    readonly property bool screenshotReady: CaptureService.screenshotAvailable
        && !CaptureService.busy && !CaptureService.recording
    readonly property bool recordingReady: CaptureService.recordingAvailable
        && !CaptureService.busy
    // One line under the title that explains any disabled control.
    readonly property bool noticeIsError: CaptureService.errorMessage.length > 0
        && !CaptureService.busy && !CaptureService.recording
    readonly property string notice: {
        if (CaptureService.busy)
            return CaptureService.statusMessage
        if (CaptureService.recording)
            return "Screenshots are paused while recording"
        if (noticeIsError)
            return CaptureService.errorMessage
        if (CaptureService.statusMessage === "Checking capture tools…")
            return CaptureService.statusMessage
        if (!CaptureService.screenshotAvailable && !CaptureService.recordingAvailable)
            return "Install grim, slurp, wl-clipboard and wf-recorder to capture"
        if (!CaptureService.screenshotAvailable)
            return "Screenshots need grim and wl-clipboard"
        if (!CaptureService.recordingAvailable)
            return "Recording needs wf-recorder"
        return "Screenshots and screen recording"
    }
    readonly property bool showLatest: !CaptureService.recording
        && (CaptureService.lastCaptureKind === "screenshot"
            ? CaptureService.lastScreenshotPath.length > 0
            : CaptureService.lastCaptureKind === "recording"
                && CaptureService.lastRecordingPath.length > 0)
    readonly property string latestPath: CaptureService.lastCaptureKind === "recording"
        ? CaptureService.lastRecordingPath : CaptureService.lastScreenshotPath

    signal dismissRequested(bool forceDormant)

    function px(size: real): int {
        return Config.island.expandedPixelSize(size, false)
    }

    function requestScreenshot(mode: string): void {
        if (CaptureService.scheduleDelayedScreenshot(mode, monitorName,
                screenshotOutputMode, delaySeconds))
            dismissRequested(true)
    }

    function requestRecording(): void {
        const scheduled = CaptureService.scheduleRecording(recordingTarget,
            monitorName, includeSystemAudio)
        // Region selection needs the shell to release its focus grab before
        // slurp starts. Monitor recording remains visible as a background mode.
        if (scheduled && recordingTarget === "region")
            dismissRequested(true)
    }

    // Tools can be installed while the shell runs; check again on open.
    onVisibleChanged: if (visible) CaptureService.refreshAvailability()

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space3

        // Header
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 46
            spacing: Theme.space3

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignBottom
                spacing: 0

                Text {
                    text: "Capture"
                    color: Theme.surfaceText
                    font.family: Typefaces.numeral
                    font.pixelSize: root.px(26)
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 0.8
                }
                Text {
                    objectName: "capture-notice"
                    Layout.fillWidth: true
                    text: root.notice
                    elide: Text.ElideRight
                    color: root.noticeIsError ? Theme.error : Theme.surfaceVariantText
                    font.family: Typefaces.soft
                    font.pixelSize: root.px(Theme.textSmall)
                }
            }

            // Latest capture: a thumbnail and three quiet actions.
            Rectangle {
                objectName: "capture-latest"
                visible: root.showLatest
                Layout.alignment: Qt.AlignBottom
                Layout.preferredHeight: 44
                Layout.preferredWidth: latestRow.implicitWidth + Theme.space1 * 2 + Theme.space2
                Layout.maximumWidth: root.width * 0.48
                radius: Theme.radiusMedium
                color: Theme.fillSubtle
                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                border.color: Theme.hairline

                RowLayout {
                    id: latestRow
                    anchors.fill: parent
                    anchors.leftMargin: Theme.space1
                    anchors.rightMargin: Theme.space2
                    spacing: Theme.space2

                    ClippingRectangle {
                        Layout.preferredWidth: 60
                        Layout.preferredHeight: 36
                        radius: Theme.radiusSmall
                        color: Theme.fillHover

                        Image {
                            id: latestThumb
                            anchors.fill: parent
                            visible: status === Image.Ready
                            source: root.visible && CaptureService.lastCaptureKind === "screenshot"
                                && CaptureService.lastScreenshotPath
                                ? "file://" + CaptureService.lastScreenshotPath : ""
                            sourceSize.width: 120
                            sourceSize.height: 72
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: false
                        }
                        Text {
                            anchors.centerIn: parent
                            visible: !latestThumb.visible
                            text: CaptureService.lastCaptureKind === "recording"
                                ? Icons.video : Icons.image
                            color: Theme.surfaceVariantText
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                        }
                        TapHandler { onTapped: CaptureService.openPath(root.latestPath) }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.maximumWidth: 150
                        spacing: 0
                        Kicker {
                            text: CaptureService.lastCaptureKind === "recording"
                                ? "Latest recording" : "Latest screenshot"
                            size: Theme.textCaption - 2
                        }
                        Text {
                            Layout.fillWidth: true
                            text: CaptureService.fileName(root.latestPath)
                            color: Theme.surfaceText
                            elide: Text.ElideMiddle
                            font.family: Typefaces.soft
                            font.pixelSize: root.px(Theme.textSmall)
                        }
                    }
                    IconButton {
                        icon: Icons.externalLink
                        label: "Open"
                        onActivated: CaptureService.openPath(root.latestPath)
                    }
                    IconButton {
                        visible: CaptureService.lastCaptureKind === "screenshot"
                            && CaptureService.clipboardAvailable
                        icon: Icons.copy
                        label: "Copy to clipboard"
                        onActivated: CaptureService.copyImage(root.latestPath)
                    }
                    IconButton {
                        icon: Icons.folderOpen
                        label: "Open folder"
                        onActivated: CaptureService.openFolder(CaptureService.lastCaptureKind)
                    }
                }
            }
        }

        // Screenshot tiles
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 96
            spacing: Theme.space2

            Repeater {
                model: [
                    { mode: "region", title: "Region", detail: "Draw an area",
                        hint: "Super ⇧ S" },
                    { mode: "active", title: "Window", detail: "The focused window",
                        hint: "" },
                    { mode: "monitor", title: "This display",
                        detail: root.monitorName || "Focused display", hint: "" },
                    { mode: "full", title: "All displays", detail: "The whole desktop",
                        hint: "Super S" }
                ]

                delegate: Rectangle {
                    id: tile
                    required property var modelData
                    readonly property bool enabledTile: root.screenshotReady
                        && (modelData.mode !== "region" || CaptureService.regionAvailable)
                    readonly property bool hot: enabledTile && (tileHover.hovered || activeFocus)
                    objectName: "capture-tile-" + modelData.mode
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    radius: Theme.radiusLarge
                    color: hot ? Theme.fillHover : Theme.fillSubtle
                    border.width: Config.island.expandedItemBordersEnabled || activeFocus ? 1 : 0
                    border.color: activeFocus ? Theme.primary : Theme.hairline
                    opacity: enabledTile ? 1 : 0.44
                    activeFocusOnTab: enabledTile
                    Accessible.role: Accessible.Button
                    Accessible.name: "Screenshot: " + modelData.title
                    Accessible.description: modelData.detail
                    Accessible.onPressAction: if (enabledTile) root.requestScreenshot(modelData.mode)
                    Keys.onReturnPressed: if (enabledTile) root.requestScreenshot(modelData.mode)
                    Keys.onEnterPressed: if (enabledTile) root.requestScreenshot(modelData.mode)
                    Keys.onSpacePressed: if (enabledTile) root.requestScreenshot(modelData.mode)

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Theme.space3
                        spacing: 2

                        CaptureGlyph {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 30
                            mode: tile.modelData.mode
                            hot: tile.hot
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.space1
                            spacing: Theme.space1
                            Text {
                                Layout.fillWidth: true
                                text: tile.modelData.title
                                color: Theme.surfaceText
                                elide: Text.ElideRight
                                font.family: Typefaces.softMedium
                                font.pixelSize: root.px(Theme.textBody - 1)
                                font.weight: Font.Medium
                            }
                            Rectangle {
                                visible: tile.modelData.hint.length > 0
                                    && tile.width > 150
                                Layout.preferredWidth: hintText.implicitWidth + 10
                                Layout.preferredHeight: hintText.implicitHeight + 4
                                radius: Theme.radiusSmall
                                color: "transparent"
                                border.width: 1
                                border.color: Theme.hairline
                                Text {
                                    id: hintText
                                    anchors.centerIn: parent
                                    text: tile.modelData.hint
                                    color: Theme.surfaceVariantText
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: root.px(Theme.textCaption - 2)
                                }
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: tile.modelData.detail
                            color: Theme.surfaceVariantText
                            elide: Text.ElideRight
                            font.family: Typefaces.soft
                            font.pixelSize: root.px(Theme.textCaption)
                        }
                    }

                    HoverHandler {
                        id: tileHover
                        cursorShape: tile.enabledTile ? Qt.PointingHandCursor : Qt.ArrowCursor
                    }
                    TapHandler {
                        enabled: tile.enabledTile
                        onTapped: root.requestScreenshot(tile.modelData.mode)
                    }
                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }
            }
        }

        // Options
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space4

            OptionGroup {
                objectName: "capture-output"
                label: "After capture"
                current: root.screenshotOutputMode
                options: [
                    { value: "both", label: "Save + copy", enabled: CaptureService.clipboardAvailable },
                    { value: "save", label: "Save", enabled: true },
                    { value: "copy", label: "Copy", enabled: CaptureService.clipboardAvailable }
                ]
                onChosen: value => root.screenshotOutputMode = value
            }
            OptionGroup {
                objectName: "capture-delay"
                label: "Delay"
                current: String(root.delaySeconds)
                options: CaptureService.delayChoices.map(seconds => ({
                    value: String(seconds), label: seconds === 0 ? "Off" : seconds + " s",
                    enabled: true
                }))
                onChosen: value => root.delaySeconds = Number(value)
            }
            Text {
                objectName: "capture-delay-hint"
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignBottom
                Layout.bottomMargin: 7
                horizontalAlignment: Text.AlignRight
                text: root.delaySeconds > 0
                    ? "The Island counts down; tap it to cancel. Region is not delayed."
                    : CaptureService.clipboardAvailable ? "" : "Copy needs wl-clipboard"
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Typefaces.soft
                font.pixelSize: root.px(Theme.textCaption)
            }
        }

        // Recording bar
        Rectangle {
            objectName: "capture-recording"
            Layout.fillWidth: true
            Layout.preferredHeight: 60
            radius: Theme.radiusLarge
            color: CaptureService.recording ? Qt.alpha(Theme.error, 0.10) : Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled || CaptureService.recording ? 1 : 0
            border.color: CaptureService.recording ? Qt.alpha(Theme.error, 0.5) : Theme.hairline
            Behavior on color { ColorAnimation { duration: Animations.fast } }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.space3
                anchors.rightMargin: Theme.space2 + 2
                spacing: Theme.space3

                Rectangle {
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    radius: width / 2
                    color: CaptureService.recording ? Qt.alpha(Theme.error, 0.18) : Theme.fillHover
                    Text {
                        anchors.centerIn: parent
                        visible: !CaptureService.recording
                        text: Icons.video
                        color: Theme.surfaceText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                    }
                    RecordingDot {
                        anchors.centerIn: parent
                        visible: CaptureService.recording
                        active: CaptureService.recording
                        dotSize: 12
                        color: Theme.error
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: CaptureService.recording
                    Layout.minimumWidth: 0
                    spacing: 0
                    Kicker {
                        text: CaptureService.recording ? "Recording" : "Screen recording"
                        color: CaptureService.recording ? Theme.error : Theme.surfaceVariantText
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: CaptureService.recording
                        text: CaptureService.elapsedLabel
                        color: Theme.surfaceText
                        font.family: Typefaces.numeral
                        font.pixelSize: root.px(22)
                        font.letterSpacing: 0.6
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        visible: !CaptureService.recording
                        text: root.recordingTarget === "region" ? "Choose an area, then record"
                            : "Records " + (root.monitorName || "this display")
                        color: Theme.surfaceText
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: root.px(Theme.textSmall)
                    }
                }

                Text {
                    visible: CaptureService.recording && root.width > 560
                    Layout.maximumWidth: 220
                    text: CaptureService.recordingFileName
                    color: Theme.surfaceVariantText
                    elide: Text.ElideMiddle
                    font.family: Typefaces.soft
                    font.pixelSize: root.px(Theme.textSmall)
                }

                Item {
                    Layout.fillWidth: true
                    visible: !CaptureService.recording
                }

                Segmented {
                    visible: !CaptureService.recording
                    current: root.recordingTarget
                    options: [
                        { value: "monitor", label: "Display", enabled: true },
                        { value: "region", label: "Region", enabled: CaptureService.regionAvailable }
                    ]
                    onChosen: value => root.recordingTarget = value
                }

                // System audio, as a labelled switch.
                Rectangle {
                    id: audioToggle
                    objectName: "capture-audio"
                    visible: !CaptureService.recording
                    Layout.preferredHeight: 32
                    Layout.preferredWidth: audioRow.implicitWidth + Theme.space3 * 2
                    radius: Theme.radiusMedium
                    color: audioHover.hovered || activeFocus ? Theme.fillHover : "transparent"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    activeFocusOnTab: true
                    Accessible.role: Accessible.CheckBox
                    Accessible.name: "Record system audio"
                    Accessible.checked: root.includeSystemAudio
                    Accessible.onToggleAction: root.includeSystemAudio = !root.includeSystemAudio
                    Accessible.onPressAction: root.includeSystemAudio = !root.includeSystemAudio
                    Keys.onSpacePressed: root.includeSystemAudio = !root.includeSystemAudio
                    Keys.onReturnPressed: root.includeSystemAudio = !root.includeSystemAudio

                    RowLayout {
                        id: audioRow
                        anchors.centerIn: parent
                        spacing: Theme.space2
                        Text {
                            text: root.includeSystemAudio ? Icons.volume : Icons.volumeMute
                            color: Theme.surfaceVariantText
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                        }
                        Text {
                            text: "Audio"
                            color: Theme.surfaceText
                            font.family: Typefaces.softMedium
                            font.pixelSize: root.px(Theme.textSmall)
                            font.weight: Font.Medium
                        }
                        Rectangle {
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 15
                            radius: height / 2
                            color: root.includeSystemAudio ? Theme.surfaceText : Theme.track
                            Rectangle {
                                width: 11
                                height: 11
                                radius: 5.5
                                anchors.verticalCenter: parent.verticalCenter
                                x: root.includeSystemAudio ? parent.width - width - 2 : 2
                                color: root.includeSystemAudio ? Theme.surface : Theme.surfaceVariantText
                                Behavior on x { NumberAnimation { duration: Animations.fast } }
                            }
                        }
                    }
                    HoverHandler { id: audioHover }
                    TapHandler { onTapped: root.includeSystemAudio = !root.includeSystemAudio }
                }

                Rectangle {
                    id: recordButton
                    objectName: "capture-record-button"
                    Layout.preferredHeight: 38
                    Layout.preferredWidth: recordLabel.implicitWidth + 34 + Theme.space4
                    radius: height / 2
                    color: CaptureService.recording
                        ? Qt.alpha(Theme.error, recordHover.hovered ? 0.34 : 0.24)
                        : recordHover.hovered ? Theme.surfaceText : Qt.alpha(Theme.surfaceText, 0.9)
                    border.width: activeFocus ? 2 : 0
                    border.color: Theme.primary
                    opacity: root.recordingReady ? 1 : 0.42
                    activeFocusOnTab: root.recordingReady
                    Accessible.role: Accessible.Button
                    Accessible.name: recordLabel.text
                    function activate(): void {
                        if (!root.recordingReady)
                            return
                        if (CaptureService.recording)
                            CaptureService.stopRecording()
                        else
                            root.requestRecording()
                    }
                    Accessible.onPressAction: activate()
                    Keys.onReturnPressed: activate()
                    Keys.onEnterPressed: activate()
                    Keys.onSpacePressed: activate()

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: Theme.space2
                        Rectangle {
                            // A square for stop, a dot for record.
                            Layout.preferredWidth: 10
                            Layout.preferredHeight: 10
                            radius: CaptureService.recording ? 2 : 5
                            color: Theme.error
                        }
                        Text {
                            id: recordLabel
                            text: CaptureService.recording ? (CaptureService.stopping ? "Saving…" : "Stop")
                                : CaptureService.preparingRecording ? "Starting…" : "Record"
                            color: CaptureService.recording ? Theme.error : Theme.surface
                            font.family: Typefaces.softMedium
                            font.pixelSize: root.px(Theme.textSmall + 1)
                            font.weight: Font.Medium
                        }
                    }
                    HoverHandler {
                        id: recordHover
                        cursorShape: root.recordingReady ? Qt.PointingHandCursor : Qt.ArrowCursor
                    }
                    TapHandler {
                        enabled: root.recordingReady
                        onTapped: recordButton.activate()
                    }
                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }
            }
        }
    }

    // A small drawing of what a screenshot mode takes: the display outline,
    // with the captured part filled in.
    component CaptureGlyph: Item {
        id: glyph
        property string mode: "monitor"
        property bool hot: false
        readonly property color line: hot ? Theme.surfaceText : Qt.alpha(Theme.surfaceVariantText, 0.7)
        readonly property color fill: hot ? Qt.alpha(Theme.primary, 0.42) : Qt.alpha(Theme.surfaceText, 0.16)
        // Screen box: 16:10, fitted to the space, two displays side by side
        // for "full".
        readonly property int screens: mode === "full" ? 2 : 1
        readonly property real gapX: 6
        readonly property real boxW: Math.min((width - gapX * (screens - 1)) / screens,
            (height - 8) * 1.6, 92)
        readonly property real boxH: boxW / 1.6

        Row {
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -2
            spacing: glyph.gapX

            Repeater {
                model: glyph.screens
                Item {
                    width: glyph.boxW
                    height: glyph.boxH + 6

                    Rectangle {
                        id: screen
                        width: parent.width
                        height: glyph.boxH
                        radius: 4
                        color: glyph.mode === "full" || glyph.mode === "monitor"
                            ? glyph.fill : "transparent"
                        border.width: 1.5
                        border.color: glyph.line
                        Behavior on color { ColorAnimation { duration: Animations.fast } }

                        // Window: a smaller frame with a title bar.
                        Rectangle {
                            visible: glyph.mode === "active"
                            x: parent.width * 0.2
                            y: parent.height * 0.2
                            width: parent.width * 0.6
                            height: parent.height * 0.6
                            radius: 3
                            color: glyph.fill
                            border.width: 1.5
                            border.color: glyph.line
                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.topMargin: Math.max(4, parent.height * 0.22)
                                height: 1.5
                                color: glyph.line
                            }
                        }

                        // Region: corner brackets around a lightly filled area.
                        Item {
                            visible: glyph.mode === "region"
                            x: parent.width * 0.18
                            y: parent.height * 0.24
                            width: parent.width * 0.5
                            height: parent.height * 0.52
                            Rectangle {
                                anchors.fill: parent
                                color: glyph.fill
                            }
                            Repeater {
                                model: 4
                                Item {
                                    required property int index
                                    readonly property real arm: Math.max(5, glyph.boxW * 0.1)
                                    x: index % 2 === 0 ? -1 : parent.width - arm + 1
                                    y: index < 2 ? -1 : parent.height - arm + 1
                                    width: arm
                                    height: arm
                                    Rectangle {
                                        width: parent.width
                                        height: 2
                                        y: index < 2 ? 0 : parent.height - 2
                                        color: glyph.line
                                    }
                                    Rectangle {
                                        width: 2
                                        height: parent.height
                                        x: index % 2 === 0 ? 0 : parent.width - 2
                                        color: glyph.line
                                    }
                                }
                            }
                        }
                    }
                    // Stand.
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        width: parent.width * 0.3
                        height: 1.5
                        radius: 1
                        color: glyph.line
                    }
                }
            }
        }
    }

    // A labelled segmented control.
    component OptionGroup: ColumnLayout {
        id: group
        property string label: ""
        property string current: ""
        property var options: []
        signal chosen(string value)
        spacing: Theme.space1
        Kicker { text: group.label; size: Theme.textCaption - 2 }
        Segmented {
            current: group.current
            options: group.options
            onChosen: value => group.chosen(value)
        }
    }

    component Segmented: Rectangle {
        id: segmented
        property string current: ""
        property var options: []
        signal chosen(string value)
        implicitWidth: segmentRow.implicitWidth + 6
        implicitHeight: 30
        radius: Theme.radiusMedium
        color: Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Theme.hairline

        Row {
            id: segmentRow
            anchors.centerIn: parent
            spacing: 2
            Repeater {
                model: segmented.options
                delegate: Rectangle {
                    id: segment
                    required property var modelData
                    readonly property bool selected: segmented.current === modelData.value
                    width: segmentText.implicitWidth + Theme.space3 * 2
                    height: segmented.height - 6
                    radius: Theme.radiusSmall
                    color: selected ? Theme.fillSelected
                        : segmentHover.hovered && modelData.enabled ? Theme.fillHover : "transparent"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.primary
                    opacity: modelData.enabled ? 1 : 0.4
                    activeFocusOnTab: modelData.enabled
                    Accessible.role: Accessible.RadioButton
                    Accessible.name: modelData.label
                    Accessible.checked: selected
                    Accessible.onPressAction: if (modelData.enabled) segmented.chosen(modelData.value)
                    Keys.onSpacePressed: if (modelData.enabled) segmented.chosen(modelData.value)
                    Keys.onReturnPressed: if (modelData.enabled) segmented.chosen(modelData.value)
                    Text {
                        id: segmentText
                        anchors.centerIn: parent
                        text: segment.modelData.label
                        color: segment.selected ? Theme.surfaceText : Theme.surfaceVariantText
                        font.family: Typefaces.softMedium
                        font.pixelSize: root.px(Theme.textSmall)
                        font.weight: Font.Medium
                    }
                    HoverHandler { id: segmentHover }
                    TapHandler {
                        enabled: segment.modelData.enabled
                        onTapped: segmented.chosen(segment.modelData.value)
                    }
                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }
            }
        }
    }

    component IconButton: Rectangle {
        id: button
        property string icon: ""
        property string label: ""
        signal activated()
        Layout.preferredWidth: 28
        Layout.preferredHeight: 28
        radius: Theme.radiusSmall
        color: buttonHover.hovered || activeFocus ? Theme.fillHover : "transparent"
        border.width: activeFocus ? 1 : 0
        border.color: Theme.primary
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: activated()
        Keys.onSpacePressed: activated()
        Keys.onReturnPressed: activated()
        Text {
            anchors.centerIn: parent
            text: button.icon
            color: buttonHover.hovered ? Theme.surfaceText : Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall - 1, true)
        }
        HoverHandler { id: buttonHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: button.activated() }
    }
}
