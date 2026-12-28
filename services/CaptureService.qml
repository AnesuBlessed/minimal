pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

QtObject {
    id: root

    // Assumed present (every install ships them) until the probe says
    // otherwise: waiting for the probe left every control disabled for as
    // long as a busy login took to run it. A tool that is really missing
    // makes the helper fail with its name, so nothing is hidden.
    property bool screenshotAvailable: true
    property bool clipboardAvailable: true
    property bool recordingAvailable: true
    property bool regionAvailable: true
    property bool screenshotBusy: false
    property bool preparingRecording: false
    property bool recording: false
    property bool stopping: false
    property bool systemAudio: true
    property int elapsedSeconds: 0
    property double recordingStartedAt: 0
    property string lastOutputPath: ""
    // The newest finished capture, for the Capture page's "Latest" strip.
    property string lastScreenshotPath: ""
    property string lastRecordingPath: ""
    property string lastCaptureKind: ""
    property bool lastScreenshotCopied: false
    // A delayed screenshot: seconds still to wait, shown by the resting
    // Island. delaySeconds applies to the screenshot being scheduled only.
    property int delaySeconds: 0
    property double countdownEndsAt: 0
    property int countdownRemaining: 0
    readonly property var delayChoices: [0, 3, 5, 10]
    property string statusMessage: ""
    property string errorMessage: ""
    property string screenshotOutput: ""
    property string screenshotError: ""
    property string prepareOutput: ""
    property string prepareError: ""
    property string recorderError: ""
    // wf-recorder's last few lines, for a useful message when it stops.
    property var recorderLines: []
    property string pendingScreenshotMode: ""
    property string pendingScreenshotMonitor: ""
    property string pendingScreenshotOutput: "both"
    property string pendingRecordingMode: ""
    property string pendingRecordingMonitor: ""
    property bool pendingRecordingAudio: true
    property bool probed: false
    // The shell's own area selector (panels/RegionSelect.qml). The running
    // shell draws it, so it is on screen at the next frame: no slurp start.
    // purpose: screenshot | record | annotate | ocr.
    property bool selecting: false
    // Prepare each overlay during the existing settle delay. A deferred
    // binding keeps it alive as the timer hands off to the selection.
    readonly property bool selectorNeeded: selecting || toolDelay.running
        || (screenshotDelay.running && pendingScreenshotMode === "region")
        || (recordingDelay.running && pendingRecordingMode === "region")
    property string selectionPurpose: ""
    property string pendingToolPurpose: ""
    property string selectionGeometry: ""
    // Windows that a click can pick, from HyprlandService.toplevels.
    property var selectionWindows: []
    // Drop the snapshot (including window titles) on success, Esc, timeout
    // and recovery. Only selectionGeometry is needed to finish the capture.
    onSelectingChanged: if (!selecting) selectionWindows = []
    // The screen under the pointer (Enter captures it).
    property string selectionScreen: ""
    // What Enter captures: the target under the pointer, on any screen.
    property string selectionTarget: ""
    readonly property string selectionTitle: selectionPurpose === "record" ? "Record an area"
        : selectionPurpose === "annotate" ? "Mark up an area"
        : selectionPurpose === "ocr" ? "Copy text from an area" : "Screenshot an area"

    readonly property string helperPath:
        Quickshell.shellDir + "/scripts/capturectl.sh"
    readonly property string elapsedLabel: {
        const minutes = Math.floor(elapsedSeconds / 60)
        const seconds = elapsedSeconds % 60
        return String(minutes).padStart(2, "0") + ":"
            + String(seconds).padStart(2, "0")
    }
    readonly property string recordingFileName: fileName(lastOutputPath)
    readonly property string screenshotsDir: (Quickshell.env("XDG_PICTURES_DIR")
        || Quickshell.env("HOME") + "/Pictures") + "/Screenshots"
    readonly property string recordingsDir: (Quickshell.env("XDG_VIDEOS_DIR")
        || Quickshell.env("HOME") + "/Videos") + "/Recordings"
    readonly property bool busy: screenshotBusy || preparingRecording || stopping
        || screenshotDelay.running || recordingDelay.running || selecting
        || afterSelection.running || toolDelay.running

    signal screenshotFinished(bool success, string path, bool copied)
    signal recordingStarted(string path)
    signal recordingFinished(bool success, string path)

    function fileName(path: string): string {
        return path ? path.substring(path.lastIndexOf("/") + 1) : ""
    }

    function field(output: string, name: string): string {
        const prefix = name + "="
        for (const line of output.split("\n")) {
            if (line.startsWith(prefix))
                return line.substring(prefix.length)
        }
        return ""
    }

    function validScreenshotMode(mode: string): bool {
        return ["full", "monitor", "region", "active"].includes(mode)
    }

    function validOutputMode(mode: string): bool {
        return ["save", "copy", "both"].includes(mode)
    }

    function scheduleScreenshot(mode: string, monitorName: string,
            outputMode: string): bool {
        // Without the page's own display, use the focused one rather than
        // refusing the request silently.
        const monitor = monitorName || HyprlandService.focusedMonitor?.name || ""
        if (!screenshotAvailable || screenshotBusy || screenshotDelay.running
                || recording || selecting || afterSelection.running || toolDelay.running
                || !validScreenshotMode(mode) || !validOutputMode(outputMode))
            return false
        if (mode === "region" && !regionAvailable)
            return false
        if (mode === "monitor" && !monitor)
            return false
        pendingScreenshotMode = mode
        pendingScreenshotMonitor = monitor
        pendingScreenshotOutput = outputMode
        selectionGeometry = ""
        statusMessage = mode === "region" ? "Select a region"
            : "Preparing screenshot…"
        errorMessage = ""
        screenshotDelay.restart()
        return true
    }

    function takePendingScreenshot(): void {
        delaySeconds = 0
        countdownRemaining = 0
        countdownTicker.stop()
        screenshotOutput = ""
        screenshotError = ""
        screenshotBusy = true
        screenshotProcess.command = [helperPath, "screenshot",
            pendingScreenshotMode, pendingScreenshotMonitor,
            pendingScreenshotOutput].concat(pendingScreenshotMode === "region"
                && selectionGeometry ? [selectionGeometry] : [])
        screenshotProcess.running = true
    }

    // Like scheduleScreenshot, after a countdown. Region captures ignore the
    // delay: the selection itself is the wait.
    function scheduleDelayedScreenshot(mode: string, monitorName: string,
            outputMode: string, seconds: int): bool {
        const delay = mode === "region" ? 0
            : Math.max(0, Math.min(10, Math.round(Number(seconds) || 0)))
        if (delay === 0)
            return scheduleScreenshot(mode, monitorName, outputMode)
        delaySeconds = delay
        if (!scheduleScreenshot(mode, monitorName, outputMode)) {
            delaySeconds = 0
            return false
        }
        countdownEndsAt = Date.now() + delay * 1000
        countdownRemaining = delay
        statusMessage = "Screenshot in " + delay + " s"
        countdownTicker.restart()
        return true
    }

    function cancelCountdown(): bool {
        if (countdownRemaining <= 0 || !screenshotDelay.running)
            return false
        screenshotDelay.stop()
        countdownTicker.stop()
        countdownRemaining = 0
        delaySeconds = 0
        statusMessage = "Screenshot cancelled"
        errorMessage = ""
        return true
    }

    function openPath(path: string): void {
        if (path)
            Quickshell.execDetached(["xdg-open", path])
    }

    function openFolder(kind: string): void {
        const path = kind === "recording" ? recordingsDir : screenshotsDir
        // The capture helper already creates these directories before saving;
        // mkdir here was redundant. Open directly.
        Quickshell.execDetached(["xdg-open", path])
    }

    function copyImage(path: string): void {
        if (path && clipboardAvailable)
            Quickshell.execDetached(["sh", "-c", "exec wl-copy --type image/png < \"$1\"",
                "sh", path])
    }

    function scheduleRecording(mode: string, monitorName: string,
            includeSystemAudio: bool): bool {
        const monitor = monitorName || HyprlandService.focusedMonitor?.name || ""
        if (!recordingAvailable || recording || preparingRecording
                || recordingDelay.running || selecting || afterSelection.running
                || toolDelay.running
                || screenshotBusy || (mode !== "monitor" && mode !== "region"))
            return false
        if (mode === "region" && !regionAvailable)
            return false
        if (mode === "monitor" && !monitor)
            return false
        pendingRecordingMode = mode
        pendingRecordingMonitor = monitor
        pendingRecordingAudio = includeSystemAudio
        selectionGeometry = ""
        statusMessage = mode === "region" ? "Select a recording region"
            : "Preparing recording…"
        errorMessage = ""
        recordingDelay.restart()
        return true
    }

    function preparePendingRecording(): void {
        prepareOutput = ""
        prepareError = ""
        preparingRecording = true
        prepareProcess.command = [helperPath, "prepare-recording",
            pendingRecordingMode, pendingRecordingMonitor].concat(
                pendingRecordingMode === "region" && selectionGeometry
                    ? [selectionGeometry] : [])
        prepareProcess.running = true
    }

    function launchRecording(): bool {
        const outputPath = field(prepareOutput, "PATH")
        const target = field(prepareOutput, "TARGET")
        const region = field(prepareOutput, "REGION")
        const filter = field(prepareOutput, "FILTER")
        const audioSource = field(prepareOutput, "AUDIO")
        if (!outputPath || !target)
            return false

        // The helper atomically reserved this unique path; -y prevents an
        // overwrite prompt for that empty placeholder.
        // Direct scanout bypasses composition, so a fullscreen game or video
        // would send no frames to wf-recorder: the file stays empty and the
        // recorder does not even stop. The helper disables it first and
        // restores the configured value when this process exits.
        const command = ["sh", "-c", '"$0" scanout on; exec "$@"',
            root.helperPath, "wf-recorder", "-y", "-f", outputPath,
            "-c", "libx264", "-p", "preset=veryfast", "-p", "crf=20"]
        // System audio is the default output's monitor source (from the
        // helper); "default" is not a source name and recorded nothing.
        if (pendingRecordingAudio)
            command.push(audioSource ? "--audio=" + audioSource : "--audio")
        // A selected area records its whole display and crops it with
        // ffmpeg: wf-recorder's -g asks the compositor for part of the
        // screen, which started late and then failed on Hyprland. -g stays
        // as the fallback when the helper could not work out a crop.
        if (filter)
            command.push("-o", target, "-F", filter)
        else if (region)
            command.push("-g", region)
        else
            command.push("-o", target)

        lastOutputPath = outputPath
        recorderError = ""
        recorderLines = []
        recordProcess.command = command
        recordProcess.running = true
        return true
    }

    function stopRecording(): bool {
        if (!recording || stopping || !recordProcess.running)
            return false
        stopping = true
        statusMessage = "Saving recording…"
        recordProcess.signal(2)
        return true
    }

    // One entry for the capture keys (minimal-native ctl capture ...). Pressing a
    // capture key while the selector is open closes it.
    function request(action: string, outputMode: string): bool {
        const monitor = HyprlandService.focusedMonitor?.name || ""
        if (selecting) {
            cancelSelection()
            return true
        }
        if (action === "region")
            return scheduleScreenshot("region", monitor, outputMode || "copy")
        if (action === "screen")
            return scheduleScreenshot("monitor", monitor, outputMode || "both")
        if (action === "all")
            return scheduleScreenshot("full", monitor, outputMode || "both")
        if (action === "record")
            return recording ? stopRecording() : scheduleRecording("region", monitor, true)
        if (action === "annotate" || action === "ocr")
            return scheduleRegionTool(action)
        return false
    }

    // Mark up (Swappy) or copy the text of an area.
    function scheduleRegionTool(purpose: string): bool {
        if (busy || recording || !regionAvailable)
            return false
        pendingToolPurpose = purpose
        selectionGeometry = ""
        errorMessage = ""
        toolDelay.restart()
        return true
    }

    function beginSelection(purpose: string): void {
        selectionPurpose = purpose
        selectionGeometry = ""
        selectionScreen = HyprlandService.focusedMonitor?.name || ""
        selectionTarget = ""
        buildSelectionWindows()
        statusMessage = selectionTitle
        selecting = true
        selectionTimeout.restart()
    }

    // geometry: "x,y WxH" in Hyprland's logical layout (grim -g's format).
    function finishSelection(geometry: string): void {
        if (!selecting || !/^-?\d+,-?\d+ \d+x\d+$/.test(geometry))
            return
        selectionTimeout.stop()
        selectionGeometry = geometry
        selecting = false
        // The overlay is gone before the capture: wait for the compositor
        // to draw a frame without it.
        afterSelection.restart()
    }

    function cancelSelection(): void {
        if (!selecting)
            return
        selectionTimeout.stop()
        selecting = false
        const purpose = selectionPurpose
        statusMessage = purpose === "record" ? "Recording cancelled"
            : purpose === "screenshot" ? "Screenshot cancelled" : "Cancelled"
        errorMessage = ""
        if (purpose === "screenshot")
            screenshotFinished(false, "", false)
    }

    function buildSelectionWindows(): void {
        const toplevels = HyprlandService.toplevels || []
        selectionWindows = toplevels
            .map(toplevel => {
                const ipc = toplevel.lastIpcObject || {}
                return {
                    x: Number(ipc.at?.[0]), y: Number(ipc.at?.[1]),
                    width: Number(ipc.size?.[0]), height: Number(ipc.size?.[1]),
                    workspace: Number(ipc.workspace?.id ?? 0),
                    floating: !!ipc.floating, pinned: !!ipc.pinned,
                    fullscreen: Number(ipc.fullscreen ?? 0) > 0,
                    focus: Number(ipc.focusHistoryID ?? 999),
                    title: String(toplevel.title || ipc.class || ""),
                    mapped: ipc.mapped, hidden: ipc.hidden
                }
            })
            .filter(win => win.mapped !== false && !win.hidden
                && Number.isFinite(win.x) && Number.isFinite(win.y)
                && win.width > 0 && win.height > 0)
    }

    function refreshAvailability(): void {
        if (!probeProcess.running)
            probeProcess.running = true
    }

    // Clears a busy state that can no longer finish on its own: the helper
    // failed to start, its exit was missed, or a selection was abandoned.
    // Without this the Capture page could stay disabled until a restart.
    function recover(reason: string): void {
        if (screenshotProcess.running)
            screenshotProcess.signal(15)
        if (prepareProcess.running)
            prepareProcess.signal(15)
        screenshotDelay.stop()
        recordingDelay.stop()
        toolDelay.stop()
        afterSelection.stop()
        selectionTimeout.stop()
        selecting = false
        countdownTicker.stop()
        countdownRemaining = 0
        delaySeconds = 0
        screenshotBusy = false
        preparingRecording = false
        if (stopping && !recordProcess.running) {
            stopping = false
            recording = false
        }
        if (reason) {
            errorMessage = reason
            statusMessage = reason
            console.warn("Minimal CaptureService:", reason)
        }
    }

    readonly property bool helperRunning: screenshotProcess.running
        || prepareProcess.running

    // Checks once a second while busy. A flag whose process is not running
    // for two checks in a row is stale; a helper that runs past the
    // timeout (an abandoned region selection) is stopped.
    property int staleChecks: 0
    property double helperStartedAt: 0
    property Timer busyGuard: Timer {
        interval: 1000
        repeat: true
        running: root.screenshotBusy || root.preparingRecording || root.stopping
        onRunningChanged: {
            root.staleChecks = 0
            if (running)
                root.helperStartedAt = Date.now()
        }
        onTriggered: {
            const stale = (root.screenshotBusy && !root.screenshotProcess.running)
                || (root.preparingRecording && !root.prepareProcess.running)
                || (root.stopping && !root.recordProcess.running
                    && !root.checkProcess.running)
            root.staleChecks = stale ? root.staleChecks + 1 : 0
            if (root.staleChecks >= 2) {
                root.recover("")
                root.statusMessage = "Capture tools ready"
            } else if (root.helperRunning
                    && Date.now() - root.helperStartedAt > Config.capture.helperTimeout) {
                root.recover("Capture timed out, try again")
            }
        }
    }

    property Timer screenshotDelay: Timer {
        interval: (root.pendingScreenshotMode === "region"
            ? Config.capture.selectionDelay : Config.capture.shellClearDelay)
            + root.delaySeconds * 1000
        onTriggered: {
            if (root.pendingScreenshotMode === "region" && !root.selectionGeometry)
                root.beginSelection("screenshot")
            else
                root.takePendingScreenshot()
        }
    }

    property Timer toolDelay: Timer {
        interval: Config.capture.selectionDelay
        onTriggered: root.beginSelection(root.pendingToolPurpose)
    }

    property Timer afterSelection: Timer {
        interval: Config.capture.afterSelectionDelay
        onTriggered: {
            const purpose = root.selectionPurpose
            if (purpose === "screenshot") {
                root.takePendingScreenshot()
            } else if (purpose === "record") {
                root.preparePendingRecording()
            } else if (purpose === "annotate" || purpose === "ocr") {
                root.statusMessage = purpose === "ocr" ? "Reading text…" : "Opening Swappy…"
                Quickshell.execDetached([root.helperPath, purpose, root.selectionGeometry])
            }
        }
    }

    // A selector left open is closed after a while.
    property Timer selectionTimeout: Timer {
        interval: Config.capture.helperTimeout
        onTriggered: root.cancelSelection()
    }

    // Ticks once a second, aligned to the start of the countdown.
    property Timer countdownTicker: Timer {
        interval: 1000
        repeat: true
        onTriggered: {
            root.countdownRemaining = Math.max(0,
                Math.ceil((root.countdownEndsAt - Date.now() - 50) / 1000))
            if (root.countdownRemaining <= 0)
                stop()
        }
    }

    // A region selection starts almost at once: the selector sits above
    // the Island, which finishes closing behind it while you draw, and the
    // capture itself only happens after the selection.
    property Timer recordingDelay: Timer {
        interval: root.pendingRecordingMode === "region"
            ? Config.capture.selectionDelay : Config.capture.shellClearDelay
        onTriggered: {
            if (root.pendingRecordingMode === "region" && !root.selectionGeometry)
                root.beginSelection("record")
            else
                root.preparePendingRecording()
        }
    }

    property Timer elapsedTimer: Timer {
        interval: 1000
        repeat: true
        running: root.recording
        onTriggered: root.elapsedSeconds = Math.max(0,
            Math.floor((Date.now() - root.recordingStartedAt) / 1000))
    }

    property Process probeProcess: Process {
        command: [root.helperPath, "probe"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.screenshotAvailable = root.field(text, "SCREENSHOT") === "ready"
                root.clipboardAvailable = root.field(text, "CLIPBOARD") === "ready"
                root.recordingAvailable = root.field(text, "RECORDING") === "ready"
                root.regionAvailable = root.field(text, "REGION") === "ready"
            }
        }
        onExited: exitCode => {
            // A failed probe keeps the optimistic defaults: the helper
            // reports a missing tool by name when it is used.
            root.probed = true
        }
    }

    property Process screenshotProcess: Process {
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.screenshotOutput = text
        }
        stderr: StdioCollector {
            onStreamFinished: root.screenshotError = text.trim()
        }
        onExited: exitCode => {
            root.screenshotBusy = false
            if (exitCode === 0) {
                const saved = root.field(root.screenshotOutput, "SAVED") === "true"
                const copied = root.field(root.screenshotOutput, "COPIED") === "true"
                const path = root.field(root.screenshotOutput, "PATH")
                root.lastOutputPath = path
                if (path) {
                    root.lastScreenshotPath = path
                    root.lastScreenshotCopied = copied
                    root.lastCaptureKind = "screenshot"
                }
                root.statusMessage = saved && copied ? "Screenshot saved and copied"
                    : saved ? "Screenshot saved" : "Screenshot copied"
                root.errorMessage = ""
                root.screenshotFinished(true, path, copied)
            } else if (exitCode === 2) {
                root.statusMessage = "Screenshot cancelled"
                root.errorMessage = ""
                root.screenshotFinished(false, "", false)
            } else {
                root.errorMessage = root.screenshotError || "Screenshot failed"
                root.statusMessage = root.errorMessage
                root.screenshotFinished(false, "", false)
                console.warn("Minimal CaptureService screenshot:", root.errorMessage)
            }
        }
    }

    property Process prepareProcess: Process {
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.prepareOutput = text
        }
        stderr: StdioCollector {
            onStreamFinished: root.prepareError = text.trim()
        }
        onExited: exitCode => {
            root.preparingRecording = false
            if (exitCode === 0 && root.launchRecording())
                return
            if (exitCode === 2) {
                root.statusMessage = "Recording cancelled"
                root.errorMessage = ""
            } else {
                root.errorMessage = root.prepareError || "Could not start recording"
                root.statusMessage = root.errorMessage
                console.warn("Minimal CaptureService preparation:", root.errorMessage)
            }
        }
    }

    property Process recordProcess: Process {
        running: false
        stdout: SplitParser { onRead: line => {} }
        stderr: SplitParser {
            onRead: line => {
                const text = line.trim()
                // Progress lines carry no diagnosis.
                if (!text || /^frame=|^\s*\d+:\d+/.test(text))
                    return
                if (/\b(error|failed|fatal|cannot|unable|not support)/i.test(text))
                    root.recorderError = text
                root.recorderLines = root.recorderLines.concat([text]).slice(-4)
            }
        }
        onStarted: {
            root.recording = true
            root.stopping = false
            root.elapsedSeconds = 0
            root.recordingStartedAt = Date.now()
            root.statusMessage = "Recording " + root.recordingFileName
            root.errorMessage = ""
            root.recordingStarted(root.lastOutputPath)
        }
        onExited: exitCode => {
            // Put back whatever direct scanout setting the recording helper
            // changed, including when wf-recorder failed before starting.
            Quickshell.execDetached([root.helperPath, "scanout", "off"])
            const wasRecording = root.recording
            root.recording = false
            root.stopping = false
            root.elapsedSeconds = 0
            if (!wasRecording)
                return
            if (exitCode !== 0) {
                root.finishRecording(false, "wf-recorder exited with code " + exitCode)
                return
            }
            // wf-recorder can exit 0 without writing a frame (an unsupported
            // screen format, or nothing ever captured): check the file before
            // calling it saved.
            root.stopping = true
            root.statusMessage = "Saving recording…"
            root.checkProcess.command = [root.helperPath, "check-recording", root.lastOutputPath]
            root.checkProcess.running = true
        }
    }

    function finishRecording(success: bool, fallback: string): void {
        stopping = false
        const lastLine = recorderLines.length > 0 ? recorderLines[recorderLines.length - 1] : ""
        statusMessage = success ? "Recording saved" : "Recording failed"
        errorMessage = success ? ""
            : "Recording failed: " + (recorderError || lastLine || fallback)
        if (success) {
            lastRecordingPath = lastOutputPath
            lastCaptureKind = "recording"
        }
        recordingFinished(success, lastOutputPath)
        if (!success)
            console.warn("Minimal CaptureService recording:", errorMessage)
    }

    property Process checkProcess: Process {
        running: false
        stderr: StdioCollector { id: checkError }
        onExited: exitCode => root.finishRecording(exitCode === 0,
            checkError.text.trim().replace(/^capturectl: /, "") || "the recording is empty")
    }

    property IpcHandler ipc: IpcHandler {
        target: "capture"

        function screenshot(mode: string, outputMode: string): string {
            const monitorName = HyprlandService.focusedMonitor?.name || ""
            return root.scheduleScreenshot(mode, monitorName, outputMode)
                ? "SCREENSHOT_REQUESTED" : "SCREENSHOT_UNAVAILABLE"
        }

        function record(mode: string): string {
            // The record key again stops the recording.
            if (root.recording)
                return root.stopRecording() ? "RECORDING_STOP_REQUESTED" : "RECORDING_NOT_ACTIVE"
            const monitorName = HyprlandService.focusedMonitor?.name || ""
            return root.scheduleRecording(mode, monitorName, true)
                ? "RECORDING_REQUESTED" : "RECORDING_UNAVAILABLE"
        }

        function stop(): string {
            return root.stopRecording() ? "RECORDING_STOP_REQUESTED"
                : "RECORDING_NOT_ACTIVE"
        }

        function status(): string {
            return root.recording ? "recording " + root.elapsedLabel
                : root.statusMessage
        }
        function output(): string {
            return root.lastOutputPath
        }
    }

    Component.onCompleted: refreshAvailability()
}
