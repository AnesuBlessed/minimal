pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

QtObject {
    id: root

    property bool screenshotAvailable: false
    property bool clipboardAvailable: false
    property bool recordingAvailable: false
    property bool regionAvailable: false
    property bool screenshotBusy: false
    property bool preparingRecording: false
    property bool recording: false
    property bool stopping: false
    property bool systemAudio: true
    property int elapsedSeconds: 0
    property double recordingStartedAt: 0
    property string lastOutputPath: ""
    property string statusMessage: "Checking capture tools…"
    property string errorMessage: ""
    property string screenshotOutput: ""
    property string screenshotError: ""
    property string prepareOutput: ""
    property string prepareError: ""
    property string recorderError: ""
    property string pendingScreenshotMode: ""
    property string pendingScreenshotMonitor: ""
    property string pendingScreenshotOutput: "both"
    property string pendingRecordingMode: ""
    property string pendingRecordingMonitor: ""
    property bool pendingRecordingAudio: true
    // The tool check runs as soon as the shell starts. A shortcut pressed
    // before it finishes is held and replayed, so the very first
    // Super+Shift+S after login opens the selection instead of doing nothing.
    property bool probed: false
    property var queuedRequests: []

    readonly property string helperPath:
        Quickshell.shellDir + "/scripts/capturectl.sh"
    readonly property string elapsedLabel: {
        const minutes = Math.floor(elapsedSeconds / 60)
        const seconds = elapsedSeconds % 60
        return String(minutes).padStart(2, "0") + ":"
            + String(seconds).padStart(2, "0")
    }
    readonly property string recordingFileName: fileName(lastOutputPath)
    readonly property bool busy: screenshotBusy || preparingRecording || stopping
        || screenshotDelay.running || recordingDelay.running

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
        if (!probed) {
            queuedRequests = queuedRequests.concat([{ kind: "screenshot", mode: mode,
                monitor: monitorName || "", output: outputMode }])
            refreshAvailability()
            return true
        }
        if (!screenshotAvailable || screenshotBusy || screenshotDelay.running
                || recording
                || !validScreenshotMode(mode) || !validOutputMode(outputMode))
            return false
        if (mode === "region" && !regionAvailable)
            return false
        if (mode === "monitor" && !monitorName)
            return false
        pendingScreenshotMode = mode
        pendingScreenshotMonitor = monitorName || ""
        pendingScreenshotOutput = outputMode
        statusMessage = mode === "region" ? "Select a region"
            : "Preparing screenshot…"
        errorMessage = ""
        screenshotDelay.restart()
        return true
    }

    function takePendingScreenshot(): void {
        screenshotOutput = ""
        screenshotError = ""
        screenshotBusy = true
        screenshotProcess.command = [helperPath, "screenshot",
            pendingScreenshotMode, pendingScreenshotMonitor,
            pendingScreenshotOutput]
        screenshotProcess.running = true
    }

    function scheduleRecording(mode: string, monitorName: string,
            includeSystemAudio: bool): bool {
        if (!probed) {
            queuedRequests = queuedRequests.concat([{ kind: "recording", mode: mode,
                monitor: monitorName || "", audio: includeSystemAudio }])
            refreshAvailability()
            return true
        }
        if (!recordingAvailable || recording || preparingRecording
                || recordingDelay.running
                || screenshotBusy || (mode !== "monitor" && mode !== "region"))
            return false
        if (mode === "region" && !regionAvailable)
            return false
        if (mode === "monitor" && !monitorName)
            return false
        pendingRecordingMode = mode
        pendingRecordingMonitor = monitorName || ""
        pendingRecordingAudio = includeSystemAudio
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
            pendingRecordingMode, pendingRecordingMonitor]
        prepareProcess.running = true
    }

    function launchRecording(): bool {
        const outputPath = field(prepareOutput, "PATH")
        const target = field(prepareOutput, "TARGET")
        const region = field(prepareOutput, "REGION")
        if (!outputPath || !target)
            return false

        // The helper atomically reserved this unique path; -y prevents an
        // overwrite prompt for that empty placeholder.
        const command = ["wf-recorder", "-y", "-f", outputPath, "-c", "libx264",
            "-p", "preset=veryfast", "-p", "crf=20"]
        if (pendingRecordingAudio)
            command.push("--audio=default")
        if (region)
            command.push("-g", region)
        else
            command.push("-o", target)

        lastOutputPath = outputPath
        recorderError = ""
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
                || (root.stopping && !root.recordProcess.running)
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
        interval: Config.capture.shellClearDelay
        onTriggered: root.takePendingScreenshot()
    }

    property Timer recordingDelay: Timer {
        interval: Config.capture.shellClearDelay
        onTriggered: root.preparePendingRecording()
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
            // A re-check when the page opens must not hide the last result.
            if (exitCode !== 0)
                root.statusMessage = "Capture tools unavailable"
            else if (root.statusMessage === "Checking capture tools…"
                    || root.statusMessage === "Capture tools unavailable")
                root.statusMessage = "Capture tools ready"
            root.probed = true
            // Replay in order. A capture already in progress makes a later
            // request return false, exactly as a second key press would.
            const requests = root.queuedRequests
            root.queuedRequests = []
            for (const request of requests) {
                if (request.kind === "screenshot")
                    root.scheduleScreenshot(request.mode, request.monitor, request.output)
                else
                    root.scheduleRecording(request.mode, request.monitor, request.audio)
            }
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
                if (/\b(error|failed|fatal)\b/i.test(line))
                    root.recorderError = line.trim()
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
            const wasRecording = root.recording
            root.recording = false
            root.stopping = false
            root.elapsedSeconds = 0
            if (!wasRecording)
                return
            const success = exitCode === 0
            root.statusMessage = success ? "Recording saved" : "Recording stopped unexpectedly"
            root.errorMessage = success ? ""
                : (root.recorderError || "Recording backend exited unexpectedly")
            root.recordingFinished(success, root.lastOutputPath)
            if (!success)
                console.warn("Minimal CaptureService recording:", root.errorMessage)
        }
    }

    property IpcHandler ipc: IpcHandler {
        target: "capture"

        function screenshot(mode: string, outputMode: string): string {
            const monitorName = HyprlandService.focusedMonitor?.name || ""
            return root.scheduleScreenshot(mode, monitorName, outputMode)
                ? "SCREENSHOT_REQUESTED" : "SCREENSHOT_UNAVAILABLE"
        }

        function record(mode: string): string {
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