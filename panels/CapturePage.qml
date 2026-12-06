import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

Item {
    id: root

    property var monitor
    property string screenshotOutputMode: CaptureService.clipboardAvailable
        ? "both" : "save"
    property string recordingTarget: "monitor"
    property bool includeSystemAudio: true
    readonly property string monitorName: monitor?.name || ""
    readonly property bool screenshotReady: CaptureService.screenshotAvailable
        && !CaptureService.busy && !CaptureService.recording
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

    // Tools can be installed while the shell runs; check again on open.
    onVisibleChanged: if (visible) CaptureService.refreshAvailability()

    TextMetrics {
        id: screenshotTitleMetrics
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
        text: "M"
    }

    TextMetrics {
        id: screenshotSubtitleMetrics
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
        text: "M"
    }

    TextMetrics {
        id: recordingTitleMetrics
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
        text: "M"
    }

    TextMetrics {
        id: recordingSubtitleMetrics
        font.family: Config.appearance.monoFontFamily
        font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
        text: "M"
    }

    TextMetrics {
        id: outputLabelMetrics
        font.family: Config.appearance.monoFontFamily
        font.pixelSize: Config.island.expandedPixelSize(9, false)
        text: "M"
    }

    signal dismissRequested(bool forceDormant)

    function requestScreenshot(mode: string): void {
        if (CaptureService.scheduleScreenshot(mode, monitorName,
                screenshotOutputMode))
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

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space3

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 46
            spacing: Theme.space2

            ColumnLayout {
                Layout.alignment: Qt.AlignBottom
                spacing: 0

                Text {
                    text: "Capture"
                    color: Theme.surfaceText
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(26, false)
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 0.8
                }
                Text {
                    Layout.maximumWidth: root.width * 0.7
                    text: root.notice
                    elide: Text.ElideRight
                    color: root.noticeIsError ? Theme.error : Theme.surfaceVariantText
                    font.family: Typefaces.soft
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                }
            }

            Item {
                Layout.fillWidth: true
            }

            Rectangle {
                visible: CaptureService.recording
                Layout.alignment: Qt.AlignBottom
                Layout.preferredWidth: recordingHeaderText.implicitWidth
                    + Theme.space4 * 2
                Layout.preferredHeight: 30
                radius: height / 2
                color: Qt.alpha(Theme.error, 0.14)

                Text {
                    id: recordingHeaderText
                    anchors.centerIn: parent
                    text: "Recording  " + CaptureService.elapsedLabel
                    color: Theme.error
                    font.features: { "tnum": 1 }
                    font.family: Typefaces.softMedium
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                    font.weight: Font.Medium
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.space3

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.radiusLarge
                color: Qt.alpha(Theme.surfaceContainer, 0.74)
                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                border.color: Qt.alpha(Theme.outlineVariant, 0.42)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Theme.space4
                    spacing: Theme.space3

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: screenshotTitleMetrics.height
                            + screenshotSubtitleMetrics.height
                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            text: Icons.camera
                            color: Theme.surfaceText
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(Theme.iconMedium, true)
                        }
                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            text: "Screenshot"
                            color: Theme.surfaceVariantText
                            font.family: Typefaces.headingSemiBold
                            font.pixelSize: Config.island.expandedPixelSize(9, false)
                            font.weight: Font.DemiBold
                            font.capitalization: Font.AllUppercase
                            font.letterSpacing: 1.1
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        columns: 2
                        rowSpacing: Theme.space2
                        columnSpacing: Theme.space2

                        Repeater {
                            model: [
                                { mode: "full", icon: Icons.monitor, title: "All displays",
                                    detail: "The complete desktop" },
                                { mode: "monitor", icon: Icons.layers, title: "This display",
                                    detail: root.monitorName || "Focused display" },
                                { mode: "region", icon: Icons.scan, title: "Select region",
                                    detail: "Draw an area to capture" },
                                { mode: "active", icon: Icons.appWindow, title: "Active window",
                                    detail: "The currently focused window" }
                            ]

                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: Theme.radiusMedium
                                color: shotHover.hovered
                                    ? Theme.surfaceContainerHigh
                                    : Qt.alpha(Theme.surfaceContainerHigh, 0.50)
                                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                                border.color: shotHover.hovered
                                    ? Theme.hairline
                                    : Qt.alpha(Theme.outlineVariant, 0.34)
                                opacity: root.screenshotReady ? 1 : 0.44

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: Theme.space3
                                    spacing: Theme.space2
                                    Text {
                                        text: modelData.icon
                                        color: Theme.surfaceText
                                        font.family: Icons.family
                                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconMedium, true)
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        Text {
                                            text: modelData.title
                                            color: Theme.surfaceText
                                            font.family: Typefaces.softMedium
                                            font.pixelSize: Config.island.expandedPixelSize(12, false)
                                            font.weight: Font.Medium
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.detail
                                            color: Theme.surfaceVariantText
                                            elide: Text.ElideRight
                                            font.family: Typefaces.soft
                                            font.pixelSize: Config.island.expandedPixelSize(10, false)
                                        }
                                    }
                                }

                                HoverHandler { id: shotHover }
                                TapHandler {
                                    enabled: root.screenshotReady
                                    onTapped: root.requestScreenshot(modelData.mode)
                                }
                                Behavior on color {
                                    ColorAnimation { duration: Animations.fast }
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: outputLabelMetrics.height
                            + Theme.space1 + outputModeRow.implicitHeight
                        spacing: Theme.space1
                        RowLayout {
                            id: outputModeRow
                            Layout.fillWidth: true
                            spacing: Theme.space1
                            Repeater {
                                model: [
                                    { value: "both", label: "Save + copy" },
                                    { value: "save", label: "Save file" },
                                    { value: "copy", label: "Clipboard" }
                                ]
                                delegate: Rectangle {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 30
                                    radius: height / 2
                                    color: root.screenshotOutputMode === modelData.value
                                        ? Theme.fillSelected
                                        : outputHover.hovered
                                            ? Theme.fillHover : "transparent"
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        color: root.screenshotOutputMode === modelData.value
                                            ? Theme.surfaceText
                                            : Theme.surfaceVariantText
                                        font.family: Typefaces.softMedium
                                        font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                                        font.weight: Font.Medium
                                    }
                                    HoverHandler { id: outputHover }
                                    TapHandler {
                                        enabled: modelData.value === "save"
                                            || CaptureService.clipboardAvailable
                                        onTapped: root.screenshotOutputMode = modelData.value
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 228
                Layout.fillHeight: true
                radius: Theme.radiusLarge
                color: Theme.fillSubtle
                border.width: Config.island.expandedItemBordersEnabled || CaptureService.recording ? 1 : 0
                border.color: CaptureService.recording
                    ? Qt.alpha(Theme.error, 0.5) : Theme.hairline

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Theme.space4
                    spacing: Theme.space3

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: recordingTitleMetrics.height
                            + recordingSubtitleMetrics.height
                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            text: Icons.record
                            color: CaptureService.recording ? Theme.error : Theme.surfaceText
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(Theme.iconMedium, true)
                        }
                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            text: "Screen recording"
                            color: Theme.surfaceVariantText
                            font.family: Typefaces.headingSemiBold
                            font.pixelSize: Config.island.expandedPixelSize(9, false)
                            font.weight: Font.DemiBold
                            font.capitalization: Font.AllUppercase
                            font.letterSpacing: 1.1
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.space1
                        Text {
                            text: "Capture"
                            color: Theme.surfaceVariantText
                            font.family: Typefaces.headingSemiBold
                            font.pixelSize: Config.island.expandedPixelSize(7, false)
                            font.weight: Font.DemiBold
                            font.capitalization: Font.AllUppercase
                            font.letterSpacing: 1.1
                        }
                        Repeater {
                            model: [
                                { value: "monitor", icon: Icons.layers, label: "This display" },
                                { value: "region", icon: Icons.scan, label: "Selected region" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.preferredHeight: 42
                                radius: Theme.radiusMedium
                                color: root.recordingTarget === modelData.value
                                    ? Theme.fillSelected
                                    : targetHover.hovered ? Theme.fillHover : "transparent"
                                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                                border.color: Theme.hairline
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: Theme.space2
                                    Text {
                                        text: modelData.icon
                                        color: Theme.surfaceVariantText
                                        font.family: Icons.family
                                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.label
                                        color: Theme.surfaceText
                                        font.family: Typefaces.softMedium
                                        font.pixelSize: Config.island.expandedPixelSize(11, false)
                                        font.weight: Font.Medium
                                    }
                                    Text {
                                        visible: root.recordingTarget === modelData.value
                                        text: Icons.check
                                        color: Theme.surfaceText
                                        font.family: Icons.family
                                        font.pixelSize: Config.island.expandedPixelSize(
                                            Theme.textBody, true)
                                    }
                                }
                                HoverHandler { id: targetHover }
                                TapHandler {
                                    enabled: !CaptureService.recording
                                    onTapped: root.recordingTarget = modelData.value
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 42
                        radius: Theme.radiusMedium
                        color: audioHover.hovered ? Theme.fillHover : "transparent"
                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: Theme.space2
                            Text {
                                text: root.includeSystemAudio ? Icons.volume : Icons.volumeMute
                                color: Theme.surfaceVariantText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                            }
                            Text {
                                Layout.fillWidth: true
                                text: "System audio"
                                color: Theme.surfaceText
                                font.family: Typefaces.softMedium
                                font.pixelSize: Config.island.expandedPixelSize(11, false)
                                font.weight: Font.Medium
                            }
                            Text {
                                text: root.includeSystemAudio ? "On" : "Off"
                                color: root.includeSystemAudio
                                    ? Theme.surfaceText : Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                                font.weight: Font.Medium
                            }
                        }
                        HoverHandler { id: audioHover }
                        TapHandler {
                            enabled: !CaptureService.recording
                            onTapped: root.includeSystemAudio = !root.includeSystemAudio
                        }
                    }

                    Item { Layout.fillHeight: true }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 48
                        radius: Theme.radiusMedium
                        color: CaptureService.recording
                            ? Qt.alpha(Theme.error, recordHover.hovered ? 0.30 : 0.22)
                            : recordHover.hovered
                                ? Theme.surfaceText : Qt.alpha(Theme.surfaceText, 0.9)
                        border.width: Config.island.expandedItemBordersEnabled && CaptureService.recording ? 1 : 0
                        border.color: Qt.alpha(Theme.error, 0.72)
                        opacity: CaptureService.recordingAvailable
                            && !CaptureService.busy ? 1 : 0.42
                        RowLayout {
                            anchors.centerIn: parent
                            spacing: Theme.space2
                            RecordingDot {
                                active: CaptureService.recording
                                dotSize: CaptureService.recording ? 14 : 10
                                color: Theme.error
                            }
                            Text {
                                text: CaptureService.recording
                                    ? "Stop recording"
                                    : CaptureService.preparingRecording
                                        ? "Starting…" : "Start recording"
                                color: CaptureService.recording
                                    ? Theme.error : Theme.surface
                                font.family: Typefaces.softMedium
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall + 1, false)
                                font.weight: Font.Medium
                            }
                        }
                        HoverHandler { id: recordHover }
                        TapHandler {
                            enabled: CaptureService.recordingAvailable
                                && !CaptureService.busy
                            onTapped: CaptureService.recording
                                ? CaptureService.stopRecording()
                                : root.requestRecording()
                        }
                        Behavior on color {
                            ColorAnimation { duration: Animations.fast }
                        }
                    }
                }
            }
        }
    }
}
