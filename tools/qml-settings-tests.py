#!/usr/bin/env python3
"""Behavioral tests for core/SettingsStore.qml without a GUI or Quickshell.

Requires PySide6-Essentials. Only QtCore/QtQml are loaded (no QtGui, so no
libGL is needed). Quickshell.Io's FileView and Process are replaced by small
recording stubs, and the store is driven synchronously from JavaScript.
"""
import os
import re
import tempfile
import time
from pathlib import Path

# Force offscreen: inheriting a live Wayland session leaks pointer and
# keyboard state into these deterministic tests.
os.environ["QT_QPA_PLATFORM"] = "offscreen"
from PySide6.QtCore import Q_RETURN_ARG, QCoreApplication, QEventLoop, QMetaObject, QUrl
from PySide6.QtQml import QQmlComponent, QQmlEngine

ROOT = Path(__file__).resolve().parents[1]
app = QCoreApplication([])

STUBS = {
    "Quickshell/Io/qmldir": """module Quickshell.Io
FileView 1.0 FileView.qml
Process 1.0 Process.qml
singleton FileViewError 1.0 FileViewError.qml
""",
    "Quickshell/Io/FileView.qml": """import QtQml
QtObject {
    property string path
    property bool blockLoading
    property bool blockWrites
    property bool atomicWrites
    property bool watchChanges
    property bool printErrors
    // A saved file that is present when the store is created.
    property string content: '{"appearance":{"material":"glass"}}'
    property var writes: []
    signal loaded()
    signal loadFailed(int error)
    signal saveFailed(int error)
    signal fileChanged()
    function text(): string { return content }
    function setText(value: string): void { writes = writes.concat([value]); content = value }
    function reload(): void {}
}
""",
    "Quickshell/Io/Process.qml": """import QtQml
QtObject {
    property var command: []
    property bool running: false
    property var started: []
    signal exited(int exitCode, int exitStatus)
    onRunningChanged: if (running) started = started.concat([command])
}
""",
    "Quickshell/Io/FileViewError.qml": """pragma Singleton
import QtQml
QtObject {
    enum Code { Unknown = 0, FileNotFound = 1, PermissionDenied = 2 }
    function toString(error: int): string { return "error " + error }
}
""",
}

SCENARIO = r"""
    function check(condition, message) { if (!condition) throw new Error(message) }
    function expectedPath(value) {
        let path = String(value || "")
        if (path.indexOf("file://") === 0)
            path = decodeURIComponent(path.substring(7))
        return path
    }
    function fresh() {
        settingsFile.writes = []
        settingsFile.content = ""
        backupProcess.started = []
        backupProcess.running = false
        savesBlocked = false
        loaded = false
        values = ({})
        errorMessage = ""
        saveTimer.stop()
        savePending = false
        lastWrittenText = ""
    }
    function startTimed(): void {
        fresh()
        settingsFile.loadFailed(FileViewError.FileNotFound)
        setValue("appearance", "mode", "light")
    }
    function timedWrites(): int { return settingsFile.writes.length }
    function run(): string {
        try {
            // 0. The file is read while the store is created, not after the
            // shell's first frames (that built a Solid Island, then a Glass one).
            check(loaded && value("appearance", "material", "solid") === "glass",
                "settings must be read when the store is created")

            // 1. Valid file (legacy wrapper) loads and saves normally.
            fresh()
            settingsFile.content = '{"version":1,"settings":{"appearance":{"mode":"light"}}}'
            settingsFile.loaded()
            check(value("appearance", "mode", "dark") === "light", "legacy wrapper not read")
            setValue("appearance", "mode", "dark")
            check(settingsFile.writes.length === 0 && saveTimer.running, "write was not deferred")
            flush()
            check(settingsFile.writes.length === 1, "valid settings were not saved")
            check(JSON.parse(settingsFile.writes[0]).appearance.mode === "dark", "wrong saved value")

            // 2. Missing file: first change creates it.
            fresh()
            settingsFile.loadFailed(FileViewError.FileNotFound)
            setValue("appearance", "mode", "light")
            flush()
            check(settingsFile.writes.length === 1, "missing file was not created")

            // 3. Malformed JSON: never overwritten before a backup exists.
            fresh()
            settingsFile.content = '{"appearance": {"mode": "light",}}'
            settingsFile.loaded()
            check(savesBlocked, "malformed settings did not block saves")
            check(errorMessage.length > 0, "no error shown for malformed settings")
            check(backupProcess.started.length === 1, "backup was not started")
            const command = backupProcess.started[0]
            check(command[0] === "cp" && command[3] === expectedPath(settingsFile.path),
                "unexpected backup command")
            check(command[3].indexOf("file://") !== 0, "backup command was given a URL")
            check(command[4].indexOf(expectedPath(settingsFile.path) + ".unreadable-") === 0,
                "unexpected backup name")
            setValue("appearance", "mode", "dark")
            flush()
            check(settingsFile.writes.length === 0, "malformed settings were overwritten before backup")
            backupProcess.running = false
            backupProcess.exited(0, 0)
            check(!savesBlocked, "saves stayed blocked after a successful backup")
            flush()
            check(settingsFile.writes.length === 1, "settings were not rewritten after backup")
            check(JSON.parse(settingsFile.writes[0]).appearance.mode === "dark", "in-memory change lost")
            check(errorMessage.indexOf("copy was saved") >= 0, "backup location not reported")

            // 4. Backup failure keeps saves blocked.
            fresh()
            settingsFile.content = "not json"
            settingsFile.loaded()
            backupProcess.running = false
            backupProcess.exited(1, 0)
            setValue("appearance", "mode", "dark")
            flush()
            check(savesBlocked && settingsFile.writes.length === 0, "saved after failed backup")

            // 5. Read errors other than a missing file are treated the same way.
            fresh()
            settingsFile.loadFailed(FileViewError.PermissionDenied)
            setValue("appearance", "mode", "dark")
            flush()
            check(savesBlocked && settingsFile.writes.length === 0, "saved after unreadable file")

            // 6. Fixing the file externally unblocks saving.
            settingsFile.content = '{"appearance":{"mode":"light"}}'
            settingsFile.loaded()
            check(!savesBlocked && errorMessage === "", "valid reload did not clear the block")

            // 7. A dragged slider: many changes become one write of the last value.
            fresh()
            settingsFile.loadFailed(FileViewError.FileNotFound)
            for (let step = 72; step <= 100; step += 2)
                setSurfaceOpacity(step / 100)
            check(settingsFile.writes.length === 0, "slider steps were written immediately")
            check(saveTimer.interval === saveDelay && saveDelay > 0, "no debounce interval")
            flush()
            check(settingsFile.writes.length === 1, "slider steps were not coalesced")
            check(JSON.parse(settingsFile.writes[0]).appearance.surfaceOpacity === 1, "last slider value lost")
            flush()
            check(settingsFile.writes.length === 1, "flush without changes wrote again")

            // 8. The watcher's echo of our own write is not reparsed.
            const before = values
            settingsFile.loaded()
            check(values === before, "own write was reloaded")

            // 9. An external edit replaces values and cancels a pending write.
            setValue("appearance", "mode", "dark")
            settingsFile.content = '{"appearance":{"mode":"light"}}'
            settingsFile.loaded()
            check(!saveTimer.running && !savePending, "pending write survived an external edit")
            check(value("appearance", "mode", "") === "light", "external edit ignored")
            flush()
            check(settingsFile.writes.length === 1, "external edit was overwritten")
            return "ok"
        } catch (error) {
            return String(error)
        }
    }
"""

with tempfile.TemporaryDirectory(prefix="minimal-settings-qml-") as temp:
    base = Path(temp)
    for name, text in STUBS.items():
        path = base / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    source = (ROOT / "core/SettingsStore.qml").read_text()
    # Instantiate the singleton file directly; QtQuick is not needed for a
    # QtObject and would pull in QtGui/libGL.
    source = source.replace("pragma Singleton\n", "", 1)
    source = re.sub(r"^import QtQuick\n", "import QtQml\n", source, count=1, flags=re.M)
    last = source.rindex("}")
    (base / "Store.qml").write_text(source[:last] + SCENARIO + "\n}\n")

    engine = QQmlEngine()
    engine.addImportPath(str(base))
    component = QQmlComponent(engine, QUrl.fromLocalFile(str(base / "Store.qml")))
    store = component.create()
    assert store is not None, "\n".join(e.toString() for e in component.errors())
    result = QMetaObject.invokeMethod(store, "run", Q_RETURN_ARG(str))
    assert result == "ok", result

    # The debounce timer writes on its own once the event loop runs.
    QMetaObject.invokeMethod(store, "startTimed")
    deadline = time.monotonic() + 3
    while QMetaObject.invokeMethod(store, "timedWrites", Q_RETURN_ARG(int)) == 0:
        assert time.monotonic() < deadline, "debounced write never happened"
        app.processEvents(QEventLoop.AllEvents, 50)

print("SettingsStore persistence tests passed.")
