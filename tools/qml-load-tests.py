#!/usr/bin/env python3
"""Load every real core/ and services/ singleton in a QML engine.

Quickshell stops the whole shell when one QML file fails to compile, and
some failures only show at that point, not to qmllint or qmlformat: a
function named after a JavaScript global ("Illegal method name"), an unknown
type, a handler for a signal that does not exist, a property assigned twice.
#111 shipped `function escape()` in PolkitService.qml and the Island did not
load after the update.

Then every other QML file is compiled (types resolved, nothing created):
shell.qml reaches the Island, panels and pickers, and the dynamically loaded
picker layouts are compiled one by one.

Quickshell itself is not installable here, so its modules are stubbed with
the properties, signals and methods of Quickshell 0.3.2 that this shell uses.
The real repository files are loaded in place; the stubs never run anything.
A stub missing something the shell needs is a test failure to fix here.
"""
import os
import sys
import tempfile
from pathlib import Path

# Force offscreen: inheriting a live Wayland session leaks pointer and
# keyboard state (and needs a compositor) into these deterministic tests.
os.environ["QT_QPA_PLATFORM"] = "offscreen"
os.environ["QT_QUICK_BACKEND"] = "software"

import subprocess  # noqa: E402
from enum import IntEnum  # noqa: E402

from PySide6.QtCore import Property, QEnum, QLibraryInfo, QObject, Qt, QTimer, QUrl, Signal  # noqa: E402
from PySide6.QtGui import QGuiApplication  # noqa: E402
from PySide6.QtQml import (  # noqa: E402
    QmlAttached,
    QmlElement,
    QmlUncreatable,
    QQmlComponent,
    QQmlEngine,
    QQmlExpression,
)
from PySide6.QtQuick import QQuickWindow  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent

# Each module: {file name: QML text}. A name ending in "!" is a singleton.
QS = "import QtQuick\n"
ENUM = QS + "QtObject {{ enum E {{ {} }} function toString(v) {{ return String(v) }} }}\n"


def obj(body: str, base: str = "QtObject") -> str:
    return QS + base + " {\n" + body + "\n}\n"


RELOADABLE = "property string reloadableId; default property list<QtObject> children"
PARSER = "signal read(string data)"
MODULES = {
    "Quickshell": {
        "Singleton": obj(RELOADABLE),
        "Quickshell!": obj("""
            property string shellDir: "%ROOT%"
            property string configDir: "%ROOT%"
            property string shellRoot: "%ROOT%"
            property string workingDirectory: "%ROOT%"
            property string dataDir: "/tmp/minimal-qml-load/data"
            property string stateDir: "/tmp/minimal-qml-load/state"
            property string cacheDir: "/tmp/minimal-qml-load/cache"
            property bool watchFiles: false
            property string clipboardText
            property int processId: 1
            property string shellId: "minimal"
            property list<QtObject> screens
            function env(name) {
                const env = { HOME: "/tmp/minimal-qml-load/home", USER: "user",
                              XDG_RUNTIME_DIR: "/tmp/minimal-qml-load/run",
                              XDG_STATE_HOME: "/tmp/minimal-qml-load/state" }
                return env[name] === undefined ? undefined : env[name]
            }
            function execDetached(command) {}
            function iconPath(icon, fallback) { return "" }
            function hasThemeIcon(icon) { return false }
            function shellPath(p) { return shellDir + "/" + p }
            function statePath(p) { return stateDir + "/" + p }
            function cachePath(p) { return cacheDir + "/" + p }
            function dataPath(p) { return dataDir + "/" + p }
            function reload(hard) {}
            function inhibitReloadPopup() {}
            function hasVersion(major, minor, features) { return major === 0 && minor <= 3 }
            signal reloadCompleted()
            signal reloadFailed(string errorString)
        """),
        "Variants": obj("property var model; property list<QtObject> instances; default property Component delegate"),
        "ShellRoot": obj("property var settings; default property list<QtObject> children"),
        "Scope": obj("default property list<QtObject> children"),
        "PanelAnchors": obj("property bool left; property bool right; property bool top; property bool bottom"),
        "PanelMargins": obj("property int left; property int right; property int top; property int bottom"),
        "Region": obj("""
            property Item item; property int x; property int y; property int width; property int height
            property int shape; property int intersection; property list<Region> regions
            default property list<Region> children
        """),
        "RegionShape": ENUM.format("Rect, Ellipse"),
        "Intersection": ENUM.format("Combine, Subtract, Intersect, Xor"),
        "ExclusionMode": ENUM.format("Normal, Ignore, Auto"),
        "SystemClock": obj("""
            property int precision; property bool enabled: true; property date date
            property int hours; property int minutes; property int seconds
        """),
        "SystemClockPrecision": ENUM.format("Hours, Minutes, Seconds"),
        # A window is not an Item: children go to its content item.
        "PanelWindow": obj("""
            id: window
            property PanelAnchors anchors: PanelAnchors {}
            property PanelMargins margins: PanelMargins {}
            property QtObject screen; property color color; property bool visible: true
            property real implicitWidth; property real implicitHeight; property real width; property real height
            property int exclusiveZone; property bool focusable
            // A C++ enum property: the shell also assigns enum names ("Ignore").
            property var exclusionMode
            property bool aboveWindows: true; property Region mask; property Item contentItem: Item {}
            property var surfaceFormat; property var windowTransform
            property list<QtObject> data
            default property alias children: window.data
        """),
    },
    "Quickshell.Widgets": {
        "ClippingRectangle": QS + "Rectangle { property Item contentItem; property real contentInsideBorder }\n",
        "IconImage": QS + "Image { property bool implicitSize; property string backer }\n",
    },
    "Quickshell.Io": {
        "DataStreamParser": obj(PARSER),
        "SplitParser": obj("property string splitMarker: \"\\n\"", "DataStreamParser"),
        "StdioCollector": obj("""
            property string text; property var data; property bool waitForEnd: true
            signal streamFinished()
        """, "DataStreamParser"),
        "Process": obj("""
            property bool running; property var processId; property list<string> command
            property int startCount: 0
            onRunningChanged: if (running) startCount++
            property string workingDirectory; property var environment; property bool clearEnvironment
            property DataStreamParser stdout; property DataStreamParser stderr; property bool stdinEnabled
            signal started(); signal exited(int exitCode, int exitStatus)
            function exec(context) {} function signal(sig) {} function write(data) {} function startDetached() {}
        """),
        "FileViewAdapter": obj("signal adapterUpdated()"),
        "JsonAdapter": obj("", "FileViewAdapter"),
        "FileView": obj("""
            property string path; property bool preload: true; property bool blockLoading
            property bool blockAllReads; property bool printErrors: true; property bool blockWrites
            property bool atomicWrites: true; property bool watchChanges; property bool loaded
            default property FileViewAdapter adapter
            signal loaded(); signal loadFailed(int error); signal saved(); signal saveFailed(int error)
            signal fileChanged(); signal adapterUpdated()
            function text() { return "" } function data() { return null } function setText(t) {}
            property int reloadCount: 0
            function setData(d) {} function reload() { reloadCount++ }
            function writeAdapter() {} function waitForJob() { return true }
        """),
        "FileViewError": ENUM.format("Success, Unknown, NotFound, PermissionDenied, NotAFile"),
        "IpcHandler": obj("property bool enabled: true; property string target"),
        "DataStream": obj("property DataStreamParser parser"),
        "Socket": obj("""
            property bool connected; property string path
            signal error(int error)
            property var written: []
            function write(data) { written = written.concat([data]) } function flush() {}
        """, "DataStream"),
        "SocketServer": obj("property bool active; property string path; property Component handler"),
    },
    "Quickshell.Services.UPower": {
        "UPower!": obj("""
            property bool onBattery
            property QtObject displayDevice: QtObject {}
            property QtObject devices: QtObject { property var values: [] }
        """),
        "UPowerDeviceState": ENUM.format("Unknown, Charging, Discharging, Empty, FullyCharged, PendingCharge, PendingDischarge"),
        "UPowerDeviceType": ENUM.format("Unknown, LinePower, Battery, Ups"),
        "PowerProfiles!": obj("property int profile: 1; property bool hasPerformanceProfile; property int degradationReason; property var holds: []"),
        "PerformanceDegradationReason": ENUM.format("None, LapDetected, HighTemperature"),
        "PowerProfile": ENUM.format("PowerSaver, Balanced, Performance"),
    },
    "Quickshell.Services.Pipewire": {
        "Pipewire!": obj("""
            property bool ready
            property QtObject nodes: QtObject { property var values: [] }
            property QtObject links: QtObject { property var values: [] }
            property QtObject linkGroups: QtObject { property var values: [] }
            property QtObject defaultAudioSink; property QtObject defaultAudioSource
            property QtObject preferredDefaultAudioSink; property QtObject preferredDefaultAudioSource
        """),
        "PwObjectTracker": obj("property list<QtObject> objects"),
        "PwNodeLinkTracker": obj("property QtObject node; property list<QtObject> linkGroups"),
    },
    "Quickshell.Services.Mpris": {
        "Mpris!": obj("property QtObject players: QtObject { property var values: [] }"),
        "MprisPlayer": obj("""
            property bool isPlaying; property int playbackState
            property real position; property real length
            property string trackTitle; property string trackArtist
            property bool canControl; property bool positionSupported
            signal metadataChanged()
            signal trackChanged()
        """),
        "MprisPlaybackState": ENUM.format("Stopped, Playing, Paused"),
        "MprisLoopState": ENUM.format("None, Track, Playlist"),
    },
    "Quickshell.Services.Notifications": {
        "NotificationServer": obj("""
            property bool keepOnReload: true; property bool persistenceSupported; property bool bodySupported: true
            property bool bodyMarkupSupported; property bool bodyHyperlinksSupported; property bool bodyImagesSupported
            property bool actionsSupported; property bool actionIconsSupported; property bool imageSupported
            property bool inlineReplySupported; property var extraHints: []
            property QtObject trackedNotifications: QtObject { property var values: [] }
            signal notification(QtObject notification)
        """),
        "NotificationUrgency": ENUM.format("Low, Normal, Critical"),
        "NotificationCloseReason": ENUM.format("Expired, Dismissed, CloseRequested"),
    },
    "Quickshell.Hyprland": {
        "Hyprland!": obj("""
            property QtObject focusedMonitor; property QtObject focusedWorkspace; property QtObject activeToplevel
            property QtObject monitors: QtObject { property var values: [] }
            property QtObject workspaces: QtObject { property var values: [] }
            property QtObject toplevels: QtObject { property var values: [] }
            signal rawEvent(QtObject event)
            function dispatch(request) {} function refreshToplevels() {} function refreshMonitors() {}
            function refreshWorkspaces() {} function monitorFor(screen) { return null }
        """),
        "HyprlandFocusGrab": obj("property bool active; property list<QtObject> windows; signal cleared()"),
        "GlobalShortcut": obj("""
            property string name; property string description; property string appid
            signal pressed(); signal released()
        """),
    },
    "Quickshell.Bluetooth": {
        "Bluetooth!": obj("""
            property QtObject defaultAdapter
            property QtObject adapters: QtObject { property var values: [] }
            property QtObject devices: QtObject { property var values: [] }
        """),
        "BluetoothDeviceState": ENUM.format("Disconnected, Connected, Disconnecting, Connecting"),
        "BluetoothAdapterState": ENUM.format("Disabled, Enabled, Enabling, Disabling, Blocked"),
    },
    "Quickshell.Networking": {
        "Networking!": obj("""
            property bool wifiEnabled; property bool wifiHardwareEnabled: true; property int connectivity
            property int backend; property bool canCheckConnectivity; property bool connectivityCheckEnabled
            property QtObject devices: QtObject { property var values: [] }
            function checkConnectivity() {}
        """),
        "NetworkConnectivity": ENUM.format("Unknown, None, Portal, Limited, Full"),
        "NetworkBackendType": ENUM.format("None, NetworkManager"),
        "DeviceType": ENUM.format("None, Wifi, Wired"),
        "WifiSecurityType": ENUM.format("Wpa3SuiteB192, Sae, Wpa2Eap, Wpa2Psk, WpaEap, WpaPsk, StaticWep, DynamicWep, Leap, Owe, Open, Unknown, Wpa, Wpa2"),
        "ConnectionState": ENUM.format("Unknown, Connecting, Connected, Disconnecting, Disconnected"),
    },
    "SddmComponents": {"TextConstants": obj("")},
    # A controllable first frame, including the empty frame delivered by some
    # backends on startup. CI uses Qt Essentials without a multimedia backend.
    "QtMultimedia": {
        "VideoOutput": obj("""
            enum Mode { Stretch, PreserveAspectFit, PreserveAspectCrop }
            property int fillMode
            property QtObject player
            property QtObject videoSink: QtObject {
                property size videoSize: Qt.size(0, 0)
                signal videoFrameChanged()
            }
        """, "Item"),
        "MediaPlayer": obj("""
            id: backend
            enum Status { NoError, Infinite }
            property url source
            property int loops
            property Item videoOutput
            onVideoOutputChanged: if (videoOutput) videoOutput.player = backend
            property int activeAudioTrack: 0
            signal tracksChanged()
            signal errorOccurred(int error)
            function play() { tracksChanged() }
        """),
    },
}


# Quickshell.Wayland: WlrLayershell is an attached object (WlrLayershell.layer
# on a PanelWindow), which a QML file cannot provide.
QML_IMPORT_NAME = "Quickshell.Wayland"
QML_IMPORT_MAJOR_VERSION = 1


def _prop(kind, name, default):
    def get(self):
        return getattr(self, "_" + name, default)

    def put(self, value):
        setattr(self, "_" + name, value)
    return Property(kind, get, put)


@QmlElement
class IdleMonitor(QObject):
    timeout = _prop(float, "timeout", 0.0)
    isIdleChanged = Signal()
    isIdle = Property(bool, lambda self: False, notify=isIdleChanged)


class LayershellAttached(QObject):
    layer = _prop(int, "layer", 2)
    keyboardFocus = _prop(int, "keyboardFocus", 0)
    namespace = _prop(str, "namespace", "")
    exclusiveZone = _prop(int, "exclusiveZone", 0)


@QmlElement
@QmlUncreatable("attached only")
@QmlAttached(LayershellAttached)
class WlrLayershell(QObject):
    @staticmethod
    def qmlAttachedProperties(self, target):
        return LayershellAttached(target)


@QmlElement
@QmlUncreatable("enum")
class WlrLayer(QObject):
    @QEnum
    class Enum(IntEnum):
        Background = 0
        Bottom = 1
        Top = 2
        Overlay = 3


@QmlElement
@QmlUncreatable("enum")
class WlrKeyboardFocus(QObject):
    @QEnum
    class Enum(IntEnum):
        None_ = 0
        Exclusive = 1
        OnDemand = 2


@QmlElement
class IdleInhibitor(QObject):
    changed = Signal()
    enabled = _prop(bool, "enabled", False)
    window = _prop(QObject, "window", None)


def write_stubs(base: Path) -> None:
    for module, files in MODULES.items():
        folder = base / Path(*module.split("."))
        folder.mkdir(parents=True, exist_ok=True)
        lines = [f"module {module}"]
        for name, text in files.items():
            singleton = name.endswith("!")
            name = name.rstrip("!")
            if singleton:
                text = "pragma Singleton\n" + text
                lines.append(f"singleton {name} 1.0 {name}.qml")
            else:
                lines.append(f"{name} 1.0 {name}.qml")
            (folder / f"{name}.qml").write_text(text.replace("%ROOT%", str(ROOT)))
        (folder / "qmldir").write_text("\n".join(lines) + "\n")


def singletons(module: str) -> list:
    names = []
    for line in (ROOT / module / "qmldir").read_text().splitlines():
        parts = line.split()
        if parts and parts[0] == "singleton":
            names.append(parts[1])
    return names


def check_greeter(engine, base, problems):
    """Exercise the actual theme's background bindings without a login session."""
    theme = ROOT / "sddm/silent"
    folder = base / "greeter"
    stubs = folder / "components"
    stubs.mkdir(parents=True)
    (folder / "backgrounds").symlink_to(theme / "backgrounds", target_is_directory=True)
    (stubs / "qmldir").write_text("singleton Config Config.qml\n")
    (stubs / "Config.qml").write_text("pragma Singleton\n" + obj("""
        property bool enableAnimations: false
        property bool lockScreenDisplay: true
        property string animatedBackgroundPlaceholder: "rei.png"
        property string backgroundFillMode: "fill"
        property string lockScreenBackground: "rei.png"
        property string loginScreenBackground: "/tmp/a # b.mp4"
        property bool lockScreenUseBackgroundColor
        property bool loginScreenUseBackgroundColor
        property color loginScreenBackgroundColor: "red"
        property color lockScreenBackgroundColor: "blue"
        property int lockScreenBlur; property int loginScreenBlur
        property real lockScreenSaturation; property real loginScreenSaturation
        property real lockScreenBrightness; property real loginScreenBrightness
    """))
    (stubs / "LockScreen.qml").write_text(obj("signal loginRequested(string text, bool shift)", "Item"))
    (stubs / "LoginScreen.qml").write_text(obj("""
        property Item loginContainer: Item {}
        signal close()
        function resetFocus() {}
    """, "Item"))
    path = folder / "Main.qml"
    path.write_bytes((theme / "Main.qml").read_bytes())
    component = QQmlComponent(engine, QUrl.fromLocalFile(str(path)))
    context = engine.rootContext()
    context.setContextProperty("keyboard", None)
    model = QQmlComponent(engine)
    model.setData(obj("property int primary; function geometry(index) { return null }").encode(), QUrl())
    screen = model.create()
    context.setContextProperty("screenModel", screen)
    root = component.create()
    if root is None:
        problems.append("SDDM Main.qml: " + component.errorString())
        return

    def evaluate(code):
        expression = QQmlExpression(engine.contextForObject(root), root, code)
        value, _ = expression.evaluate()
        if expression.hasError():
            problems.append("SDDM: " + expression.error().toString())
        return value

    def expect(code):
        if evaluate(code) is not True:
            problems.append("SDDM failed: " + code)

    expect('!videoLoader.item && backgroundImage.source.toString().endsWith("rei.png")')
    evaluate('root.state = "loginState"')
    QTest.qWait(5)
    url = evaluate("videoLoader.item.player.source")
    if url != QUrl.fromLocalFile("/tmp/a # b.mp4"):
        problems.append(f"SDDM changed the absolute video path to {url!r}")
    expect("videoLoader.item.player.activeAudioTrack === -1")
    evaluate("videoLoader.item.videoSink.videoFrameChanged()")
    expect('!backgroundImage.showingVideo && backgroundImage.source.toString().endsWith("rei.png")')
    evaluate("videoLoader.item.videoSink.videoSize = Qt.size(640, 360)")
    evaluate("videoLoader.item.videoSink.videoFrameChanged()")
    expect('backgroundImage.showingVideo && !backgroundImage.source.toString()')
    evaluate('Config.lockScreenBackground = Config.loginScreenBackground')
    evaluate('root.state = "lockState"')
    expect("backgroundImage.showingVideo")
    evaluate("Config.lockScreenUseBackgroundColor = true")
    expect("!videoLoader.item && !backgroundImage.source.toString()")
    evaluate('root.state = "loginState"')
    evaluate("videoLoader.item.player.errorOccurred(1)")
    expect('!videoLoader.item && backgroundImage.source.toString().endsWith("rei.png")')
    evaluate('Config.loginScreenBackground = "rei.mp4"')
    expect('videoLoader.active && videoLoader.item.player.source.toString().endsWith("backgrounds/rei.mp4")')
    evaluate('Config.loginScreenBackground = "default.jpg"')
    expect('!videoLoader.item && backgroundImage.source.toString().endsWith("default.jpg")')
    root.deleteLater()


def check_hidden_timers(island, evaluate, expect):
    """Check the real services after closing the Island, with all I/O stubbed."""
    metrics = evaluate(island, "SystemService")
    # Fire one hidden tick synchronously. Only graph history needs new data.
    expect(metrics, "metricsTimer.running && metricsTimer.interval === 10 * Config.system.metricsInterval")
    for view in ("cpuStats", "networkStats", "memoryStats", "uptimeStats"):
        evaluate(metrics, f"{view}.reloadCount = 0")
    evaluate(metrics, "metricsTimer.triggered()")
    expect(metrics, "cpuStats.reloadCount === 1 && networkStats.reloadCount === 1")
    expect(metrics, "memoryStats.reloadCount === 0 && uptimeStats.reloadCount === 0")
    battery = evaluate(island, "BatteryService")
    evaluate(battery, """
        UPower.onBattery = true
        UPower.devices.values = [{ ready: true, isLaptopBattery: true, isPresent: true,
            energy: 25, energyCapacity: 50, state: UPowerDeviceState.Discharging }]
    """)
    expect(metrics, "metricsTimer.running && metricsTimer.interval === 15 * Config.system.metricsInterval")
    evaluate(battery, "UPower.devices.values = []; UPower.onBattery = false")

    # Weather also feeds the closed Island. Require a complete location.
    weather = evaluate(island, "WeatherService")
    expect(weather, "!configured && !refreshTimer.running")
    evaluate(weather, 'SettingsStore.setValue("weather", "locationName", "Test")')
    evaluate(weather, 'SettingsStore.setValue("weather", "latitude", 1)')
    expect(weather, "!configured && !refreshTimer.running && weatherRequest.startCount === 0")
    expect(weather, 'SettingsStore.setWeatherLocation("Test", 1, 2)')
    expect(weather, "configured && refreshTimer.running && !weatherRequest.running")
    evaluate(weather, "refreshTimer.triggered()")
    expect(weather, 'weatherRequest.startCount === 1 && weatherRequest.command[0] === "curl"')
    evaluate(weather, "SettingsStore.clearWeatherLocation()")
    evaluate(weather, "weatherRequest.running = false")
    expect(weather, "!refreshTimer.running")

    # Recovery polling pauses during an operation and stops when ready.
    wallpaper = evaluate(island, "WallpaperService")
    expect(wallpaper, "!healthTimer.running && !busy")
    evaluate(wallpaper, 'parseStatus("STATE=missing")')
    evaluate(wallpaper, "applying = true")
    expect(wallpaper, "!healthTimer.running")
    evaluate(wallpaper, "applying = false")
    expect(wallpaper, "healthTimer.running")
    evaluate(wallpaper, "healthTimer.triggered()")
    expect(wallpaper, 'busy && !healthTimer.running && operationKind === "probe"')
    expect(wallpaper, "operationProcess.startCount === 1")
    expect(wallpaper, 'operationProcess.command.join(" ") === helperPath + " wallpaper probe"')
    evaluate(wallpaper, 'operationLine("STATE=ready")')
    evaluate(wallpaper, "operationProcess.running = false; operationProcess.exited(0, 0)")
    expect(wallpaper, 'backendState === "ready" && !healthTimer.running && !busy')


def check_island_transitions(engine, screen, evaluate, expect, wait_for):
    """Exercise the outer Island with the compositor and desktop services stubbed."""
    component = QQmlComponent(engine, QUrl.fromLocalFile(str(ROOT / "island/Island.qml")))
    window = component.createWithInitialProperties({"screen": screen, "width": 800, "height": 550})
    if window is None:
        raise AssertionError(component.errorString())
    try:
        # The PanelWindow stub has no compositor to parent visual children.
        evaluate(window, "contentItem.width = width; contentItem.height = height; surface.parent = contentItem")
        expect(window, "!hoverContent.item && !expandedFrame.presented")
        evaluate(window, "islandController.enter()")
        expect(window, "hoverContent.item !== null && hoverContent.measuredWidth > 0")
        evaluate(window, 'islandController.leave(); islandController.openPage("control-center")')
        expect(window, "surface.sizeDuration === Config.animations.surfaceMorph")
        wait_for(window, "expandedFrame.enabled && expandedFrame.presented && !hoverContent.item")
        evaluate(window, 'islandController.openPage("settings")')
        expect(window, "surface.sizeDuration < Config.animations.surfaceMorph")
        wait_for(window, "expandedFrame.enabled && expandedFrame.opacity === 1")
        evaluate(window, "islandController.dismiss(true)")
        expect(window, "surface.sizeDuration === Config.animations.surfaceMorph")
        wait_for(window, "!expandedFrame.visible && !expandedFrame.presented")
    finally:
        window.deleteLater()


def check_clipboard_previews(engine, screen, evaluate, expect):
    """Feed the real panel synthetic rows without touching the clipboard."""
    component = QQmlComponent(engine, QUrl.fromLocalFile(str(ROOT / "panels/ClipboardPanel.qml")))
    panel = component.createWithInitialProperties({"screen": screen, "width": 620, "height": 526})
    if panel is None:
        raise AssertionError(component.errorString())
    try:
        evaluate(panel, "visible = true; list.height = 380")
        evaluate(panel, """
            reader.stdout.read(JSON.stringify({rows: [{id: "1", text: "Hello"}]}))
            reader.exited(0, 0)
        """)
        expect(panel, "ready && !previewDelay.running && previews.startCount === 0")
        evaluate(panel, """
            reader.stdout.read(JSON.stringify({rows: [
                {id: "2", text: "Image", image: true, previewable: true},
                {id: "1", text: "Hello"}
            ]}))
        """)
        expect(panel, "previewDelay.running")
        panel.setProperty("filter", 1)
        expect(panel, "results.length === 1 && !previewDelay.running")
        panel.setProperty("filter", 3)
        expect(panel, "previewDelay.running")
        evaluate(panel, "previewDelay.triggered()")
        expect(panel, 'previews.startCount === 1 && previews.command.slice(1).join(" ") === "clipboard-previews 2"')
        panel.setProperty("visible", False)
        expect(panel, "!previewDelay.running && !previews.running && !rows.length")
    finally:
        panel.deleteLater()


def check_notification_head(engine, island, evaluate, expect):
    """The temporary notification head mirrors even short-lived resting states."""
    component = QQmlComponent(engine, QUrl.fromLocalFile(str(ROOT / "island/NotifyStack.qml")))
    stack = component.createWithInitialProperties({
        "width": 460, "height": 300, "visible": False, "restSlot": "charging",
    })
    if stack is None:
        raise AssertionError(component.errorString())
    stack.setParentItem(island)
    expect(stack, "!notificationHead.item")
    stack.setProperty("visible", True)
    expect(stack, "notificationHead.item !== null")
    head = evaluate(stack, "notificationHead.item")
    expect(head, 'restingContent.slotKind === "charging"')
    stack.setProperty("restSlot", "media")
    expect(head, 'restingContent.slotKind === "media"')
    evaluate(stack, 'SettingsStore.setValue("island", "autoHide", true)')
    expect(stack, "detached && !notificationHead.item")
    evaluate(stack, 'SettingsStore.setValue("island", "autoHide", false)')
    expect(stack, "notificationHead.item !== null")
    stack.setProperty("visible", False)
    expect(stack, "!notificationHead.item")
    stack.deleteLater()


def check_busy_animations(engine, island, evaluate, expect, wait_for):
    """A hidden ancestor should pause busy indicators, even during a request."""
    for name in ("ConnectivityRow", "DeviceOption", "TextButton"):
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(ROOT / f"components/{name}.qml")))
        item = component.createWithInitialProperties({"busy": True})
        if item is None:
            raise AssertionError(component.errorString())
        item.setParentItem(island)
        expect(item, "busyAnimation.running")
        island.setProperty("visible", False)
        expect(item, "!busyAnimation.running")
        island.setProperty("visible", True)
        expect(item, "busyAnimation.running")
        item.setProperty("busy", False)
        expect(item, "!busyAnimation.running")
        item.deleteLater()

    island.setProperty("page", "weather")
    wait_for(island, "insightLoader.status === Loader.Ready")
    insight = evaluate(island, "insightLoader.item")
    wait_for(insight, "weatherLoader.status === Loader.Ready")
    page = evaluate(insight, "weatherLoader.item")
    evaluate(page, "WeatherService.loading = true")
    expect(page, "loadingSpin.running && !refreshSpin.running")
    evaluate(page, "WeatherService.available = true")
    expect(page, "!loadingSpin.running && refreshSpin.running")
    island.setProperty("visible", False)
    expect(page, "!loadingSpin.running && !refreshSpin.running && !clockTimer.running")
    island.setProperty("visible", True)
    expect(page, "refreshSpin.running && clockTimer.running")
    evaluate(page, 'SettingsStore.setValue("appearance", "reducedMotion", true)')
    expect(page, "!loadingSpin.running && !refreshSpin.running && refreshIcon.rotation === 0")
    evaluate(page, 'SettingsStore.setValue("appearance", "reducedMotion", false)')
    evaluate(page, "WeatherService.loading = false; WeatherService.available = false")
    expect(page, "!loadingSpin.running && !refreshSpin.running")


def check_island_pages(engine, window, evaluate, expect, wait_for):
    """Exercise the pages with overlapping consumers and synthetic content."""
    components = []

    def page(name, width=740, height=380):
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(ROOT / f"panels/{name}.qml")))
        components.append(component)
        item = component.createWithInitialProperties({"width": width, "height": height})
        if item is None:
            raise AssertionError(component.errorString())
        item.setParentItem(window.contentItem())
        return item

    # Mirrored outputs can show Battery simultaneously. Closing or replacing
    # either page must leave the other in control of the history sampler.
    first = page("BatteryPage")
    second = page("BatteryPage")
    battery = evaluate(first, "BatteryService")
    expect(battery, "historyWanted && historyUsers === 2")
    first.setVisible(False)
    expect(battery, "historyWanted && historyUsers === 1")
    first.setVisible(True)
    second.setVisible(False)
    expect(battery, "historyWanted && historyUsers === 1")
    second.deleteLater()
    first.deleteLater()
    wait_for(battery, "!historyWanted && !historySampler.running && historyUsers === 0")

    # A real QML MprisPlayer stub exercises the bindings shared by the cover
    # ring and the strip. Compact mode still has room for the cover.
    media = page("MediaPage")
    service = evaluate(media, "MediaService")
    evaluate(service, """
        activePlayer = Qt.createQmlObject(
            'import Quickshell.Services.Mpris; MprisPlayer { playbackState: MprisPlaybackState.Playing }',
            root)
    """)
    expect(media, "spectrumHolding && AudioSpectrum.wanted")
    media.setWidth(420)
    expect(media, "compact && !spectrumHolding")
    media.setWidth(740)
    expect(media, "spectrumHolding")
    evaluate(media, 'SettingsStore.setValue("appearance", "reducedMotion", true)')
    expect(media, "!spectrumHolding && !AudioSpectrum.wanted")
    evaluate(media, 'SettingsStore.setValue("appearance", "reducedMotion", false)')
    evaluate(service, "activePlayer.playbackState = MprisPlaybackState.Paused")
    expect(media, "!spectrumHolding && !AudioSpectrum.wanted")
    evaluate(service, "activePlayer.playbackState = MprisPlaybackState.Playing")
    expect(media, "spectrumHolding && AudioSpectrum.wanted")
    media.setVisible(False)
    expect(media, "!spectrumHolding && AudioSpectrum.users === 0")
    evaluate(service, "activePlayer.destroy(); activePlayer = null")
    media.deleteLater()

    calendar = page("CalendarPage", 700, 340)
    evaluate(calendar, """
        chosenDate = new Date(2028, 0, 31)
        events = [
            {date: "2028-02-29", title: "One", time: "08:00"},
            {start: new Date(2028, 1, 29, 9, 30), title: "Two"},
            {date: "2028-02-29", title: "Three"},
            {date: "2028-02-29", title: "Four"},
            {date: "2028-02-29", title: "Five"},
            {date: "2028-03-01", title: "Other"},
            {date: "invalid", title: "Bad date"}
        ]
        monthPanel.forceActiveFocus()
    """)
    expect(calendar, "monthPanel.activeFocus && !timeline.visible")
    QTest.keyClick(window, Qt.Key_PageDown)
    expect(calendar, 'dateKey(selectedDate) === "2028-02-29" && displayedMonth.getMonth() === 1')
    expect(calendar, "monthCells.some((c, i) => days.itemAt(i).selected && days.itemAt(i).hasEvents)")
    expect(calendar, 'selectedEvents.length === 5 && eventTime(selectedEvents[1]) === "09:30"')
    wait_for(calendar, "timeline.visible && timeline.clip && timeline.contentHeight > timeline.height && timeline.height > 0")
    QTest.keyClick(window, Qt.Key_Right)
    expect(calendar, 'dateKey(selectedDate) === "2028-03-01" && selectedEvents.length === 1')
    QTest.keyClick(window, Qt.Key_Down)
    expect(calendar, 'dateKey(selectedDate) === "2028-03-08" && !timeline.visible')
    QTest.keyClick(window, Qt.Key_Home)
    expect(calendar, "selectedIsToday && displayedMonth.getMonth() === ShellState.now.getMonth()")
    calendar.deleteLater()

    center = page("NotificationCenter")
    evaluate(center, """
        const now = ShellState.now
        const yesterday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1, 12)
        NotificationService.history = ["Notes","Notes","Notes","Mail","Mail"].map((appName, i) => ({
            id: i + 1, appName, title: "Test", body: "", actions: [],
            timestamp: (i < 2 ? now : yesterday).getTime()
        }))
    """)
    expect(center, 'appRunLength(0, "Today") === 2 && appRunLength(2, "Yesterday") === 1')
    expect(center, 'appRunLength(3, "Yesterday") === 2')
    evaluate(center, "NotificationService.history = []")
    center.deleteLater()

    weather = page("WeatherPage")
    evaluate(weather, "WeatherService.available = true")
    for code, tint in [(61, "water"), (82, "water"), (85, "mint"), (86, "mint"), (95, "primary")]:
        evaluate(weather, f"WeatherService.weatherCode = {code}")
        expect(weather, f"Qt.colorEqual(atmosphereTint, Theme.{tint})")
    evaluate(weather, "WeatherService.available = false")
    weather.deleteLater()

    hero = page("DashboardHeroRow", 690, 104)
    for scale, clock in [(100, "true"), (120, "false")]:
        evaluate(hero, f'SettingsStore.setValue("island", "expandedScale", {scale})')
        evaluate(hero, f'SettingsStore.setValue("appearance", "use24HourClock", {clock})')
        wait_for(hero, "dateLines.width > 0 && dateLines.height > 0 && dateLines.implicitHeight > 0")
        expect(hero, "dateLines.x >= dayNumber.x + dayNumber.width")
        expect(hero, "dateLines.y >= 0 && dateLines.y + dateLines.implicitHeight <= poster.height")
    evaluate(hero, 'SettingsStore.setValue("island", "expandedScale", 100)')
    evaluate(hero, 'SettingsStore.setValue("appearance", "use24HourClock", true)')
    hero.deleteLater()


def check_expansion(engine, problems):
    """Exercise the real page Loaders with the desktop services stubbed out."""
    def evaluate(item, code):
        expression = QQmlExpression(engine.contextForObject(item), item, code)
        value, _ = expression.evaluate()
        if expression.hasError():
            raise AssertionError(expression.error().toString())
        return value

    def expect(item, code):
        if evaluate(item, code) is not True:
            raise AssertionError(code)

    def wait_for(item, code):
        for _ in range(200):
            if evaluate(item, code) is True:
                return
            QTest.qWait(10)
        raise AssertionError("Timed out waiting for " + code)

    component = QQmlComponent(engine, QUrl.fromLocalFile(str(ROOT / "island/IslandExpanded.qml")))
    island = component.createWithInitialProperties({
        "width": 800, "height": 550, "active": True,
        "page": "settings", "settingsSection": "apps",
    })
    if island is None:
        problems.append("Could not expand the Island: " + component.errorString())
        return
    window = QQuickWindow()
    window.resize(800, 550)
    island.setParentItem(window.contentItem())
    window.show()
    try:
        # Simulate a successful startup probe before waiting on page loaders.
        evaluate(island, 'WallpaperService.parseStatus("STATE=ready")')
        wait_for(island, "settingsLoader.status === Loader.Ready")
        settings = evaluate(island, "settingsLoader.item")
        expect(settings, '!appearanceLoader.item && sectionLoader.item && section === "apps"')
        # Clicking a sidebar item must not break a future request from the shell.
        settings.setProperty("section", "media")
        expect(island, 'settingsSection === "media"')
        island.setProperty("settingsSection", "appearance")
        expect(settings, 'section === "appearance" && appearanceLoader.item !== null && !sectionLoader.item')
        swatches = settings.findChild(QObject, "accent-palette")
        advanced = settings.findChild(QObject, "advanced-settings")
        if swatches is None or swatches.property("count") != 0 or advanced is None or advanced.property("active"):
            raise AssertionError("The closed palette or Advanced section was built on entry")
        settings.setProperty("accentPaletteOpen", True)
        if swatches.property("count") != 45:
            raise AssertionError("Missing palette colors")
        settings.setProperty("accentPaletteOpen", False)
        settings.setProperty("sectionQuery", "style")
        if not advanced.property("active") or swatches.property("count") != 0:
            raise AssertionError("Search should reveal Advanced and closing the palette should free its rows")
        for section in ("account", "idle", "apps", "notifications", "sounds", "media",
                        "wallpaper", "dashboard", "shortcuts", "integrations", "island"):
            settings.setProperty("section", section)
            wait_for(settings, "sectionLoader.status === Loader.Ready")
            expect(settings, f'sectionLoader.source.toString().endsWith("/Settings{section.capitalize()}.qml")')
            expect(settings, "!appearanceLoader.item && sectionLoader.item.page === root")
            settings.setProperty("advancedOpen", True)
        for editor in ("geometry", "placement", "content", "overview"):
            settings.setProperty("islandEditor", editor)
            name = "" if editor == "overview" else editor.capitalize()
            expect(settings, f'sectionLoader.source.toString().endsWith("/SettingsIsland{name}.qml")')
            if editor == "content":
                order = settings.findChild(QObject, "hover-order-editor")
                if order is None or order.property("item") is not None:
                    raise AssertionError("Resting content should not build draggable slots")
                settings.setProperty("pillPreviewMode", "hover")
                wait_for(order, 'item !== null && item.context === "hover" && item.width > 0')
                editor_item = evaluate(order, "item")
                available = editor_item.findChild(QObject, "available-items")
                if available is None or available.property("count") != 0:
                    raise AssertionError("Assigned slots must not have duplicate tiles")
                evaluate(editor_item, 'remove("Clock")')
                expect(available, 'count === 1 && itemAt(0).itemId === "Clock"')
                evaluate(available, 'itemAt(0).clicked()')
                expect(available, "count === 0")
                expect(editor_item, 'order.includes("Clock")')
                settings.setProperty("pillPreviewMode", "expanded")
                expect(order, "item === null")
        # Evict immediately, then change the destination while the new page loads.
        island.setProperty("active", False)
        evaluate(island, "root.warmPages = ({})")
        expect(island, "!settingsLoader.item")
        island.setProperty("settingsSection", "account")
        island.setProperty("active", True)
        island.setProperty("settingsSection", "dashboard")
        wait_for(island, "settingsLoader.status === Loader.Ready")
        expect(island, 'settingsLoader.item.section === "dashboard"')

        island.setProperty("page", "control-center")
        wait_for(island, "controlCenterLoader.status === Loader.Ready")
        controls = evaluate(island, "controlCenterLoader.item")
        expect(controls, "!detailLoader.item")
        evaluate(controls, 'root.toggleSection("output")')
        expect(controls, 'detailLoader.item !== null && root.displayedSection === "output"')
        info = controls.findChild(QObject, "device-information")
        if info is None or info.property("active") or controls.findChild(QObject, "wifi-password"):
            raise AssertionError("Device editors were created for audio outputs")
        evaluate(controls, 'root.toggleSection("bluetooth")')
        wait_for(controls, 'root.displayedSection === "bluetooth"')
        evaluate(controls, 'root.showInformation({ name: "Example", paired: true })')
        if not info.property("active"):
            raise AssertionError("Bluetooth information did not open")
        evaluate(controls, "root.closeExpandedSection()")
        expect(controls, "root.detailOpen && !root.informationViewActive")
        evaluate(controls, "root.closeExpandedSection()")
        expect(controls, "!root.detailOpen && detailLoader.item !== null")
        wait_for(controls, "!detailLoader.item")

        network = evaluate(controls, "NetworkService")
        evaluate(network, """
            Networking.devices.values = [{
                type: DeviceType.Wifi, scannerEnabled: true,
                networks: { values: [
                    { name: "Test", security: WifiSecurityType.Wpa2Psk, signalStrength: 0.8 },
                    { name: "Guest", security: WifiSecurityType.Open, signalStrength: 0.5 }
                ] }
            }]
        """)
        evaluate(controls, 'root.toggleSection("wifi")')
        expect(controls, "root.detailModel.length === 2")
        wait_for(controls, "!root.detailTransitionActive")
        detail = evaluate(controls, "detailLoader.item")
        expect(detail, "scanSpin.running")
        detail.setProperty("visible", False)
        expect(detail, "!scanSpin.running && scanIcon.rotation === 0")
        detail.setProperty("visible", True)
        expect(detail, "scanSpin.running")
        # ListView manages its delegates outside the QObject parent chain.
        # Follow visual children to check that only the selected row has an editor.
        fields = """(function editors(item) {
            if (item.objectName === "wifi-password") return [item]
            return item.children.reduce((result, child) => result.concat(editors(child)), [])
        })(root)"""
        expect(controls, fields + ".length === 0")
        evaluate(controls, "root.activateOption(root.detailModel[0])")
        wait_for(controls, fields + ".length === 1 && " + fields + "[0].focus")
        evaluate(controls, fields + "[0].text = 'test-only'")
        expect(controls, 'root.wifiPassword === "test-only"')
        evaluate(controls, "root.clearWifiCredentials()")
        expect(controls, 'root.wifiPassword === "" && !root.wifiCredentialsActive')
        wait_for(controls, fields + ".length === 0")
        evaluate(controls, "root.resetDetails()")
        evaluate(network, "Networking.devices.values = []")
        check_clipboard_previews(engine, island, evaluate, expect)
        check_notification_head(engine, island, evaluate, expect)
        check_busy_animations(engine, island, evaluate, expect, wait_for)

        # Each screen can change pages independently. Home should not start
        # temperature monitoring or a PCI scan just to show CPU, RAM and disk.
        metrics = evaluate(island, "SystemService")
        expect(metrics, "!consumerVisible && !hardwareProbed && !systemProbed")
        island.setProperty("page", "overview")
        expect(metrics, "storageVisible && !temperatureTimer.running && !hardwareProbed && !systemProbed")
        expect(metrics, "metricsTimer.running && metricsTimer.interval === Config.system.metricsInterval")
        evaluate(metrics, 'setConsumerPage(root, "power")')
        expect(metrics, "storageVisible && temperatureTimer.running && hardwareProbed && !systemProbed")
        island.setProperty("page", "settings")
        expect(metrics, "!storageVisible && temperatureTimer.running")
        island.setProperty("page", "system")
        expect(metrics, "systemProbed && storageVisible && temperatureTimer.running")
        evaluate(metrics, 'setConsumerPage(root, "")')
        expect(metrics, "visibleConsumers.length === 1 && temperatureTimer.running")
        island.setProperty("page", "overview")
        expect(metrics, "storageVisible && !temperatureTimer.running")
        island.setProperty("active", False)
        expect(metrics, "!consumerVisible && !temperatureTimer.running && !storageTimer.running")

        # A lightweight date survives destruction of both nested Loaders.
        island.setProperty("page", "calendar")
        island.setProperty("active", True)
        wait_for(island, "insightLoader.status === Loader.Ready")
        insight = evaluate(island, "insightLoader.item")
        wait_for(insight, "calendarLoader.status === Loader.Ready")
        evaluate(insight, "calendarLoader.item.chosenDate = new Date(2028, 1, 29)")
        island.setProperty("active", False)
        evaluate(island, "evictionTimer.triggered()")
        wait_for(island, "!insightLoader.item")
        island.setProperty("active", True)
        wait_for(island, "insightLoader.status === Loader.Ready")
        insight = evaluate(island, "insightLoader.item")
        wait_for(insight, "calendarLoader.status === Loader.Ready")
        calendar = evaluate(insight, "calendarLoader.item")
        expect(calendar, 'dateKey(selectedDate) === "2028-02-29"')
        evaluate(calendar, "returnToToday()")
        expect(island, "calendarState.date === null")
        island.setProperty("active", False)

        check_hidden_timers(island, evaluate, expect)
        island.setVisible(False)  # The real outer frame is hidden after the close transition.
        check_island_pages(engine, window, evaluate, expect, wait_for)
        island.setVisible(True)
        check_island_transitions(engine, island, evaluate, expect, wait_for)

    except AssertionError as error:
        problems.append("Island expansion: " + str(error))
    finally:
        window.hide()
        island.deleteLater()
        window.deleteLater()


def main() -> int:
    app = QGuiApplication([])
    base = Path(tempfile.mkdtemp(prefix="minimal-qml-load-"))
    write_stubs(base / "imports")
    modules = {"core": singletons("core"), "services": singletons("services")}
    if len(modules["services"]) < 10:
        print("qml-load: services/qmldir lists too few singletons", file=sys.stderr)
        return 1

    problems = []
    # An installed Quickshell (this is a desktop checkout) puts its compiled
    # modules in Qt's import path; their plugin was built for whatever Qt was
    # current then and cannot load here. The stubs are the only Quickshell the
    # test should see, so mirror Qt's import tree without the Quickshell
    # directory and let the Python-registered stubs resolve instead.
    qt_imports = Path(QLibraryInfo.path(QLibraryInfo.LibraryPath.QmlImportsPath))
    engine = QQmlEngine()
    if qt_imports.is_dir():
        mirror = base / "qt-qml"
        mirror.mkdir()
        for entry in qt_imports.iterdir():
            if entry.name == "Quickshell":
                continue
            (mirror / entry.name).symlink_to(entry, target_is_directory=True)
        engine.setImportPathList([str(base / "imports"), str(mirror)])
    else:
        engine.addImportPath(str(base / "imports"))
    engine.warnings.connect(lambda warnings: problems.extend(
        w.toString() for w in warnings
        # Reading a property a stub leaves empty is fine; failing to compile is not.
        if "is not a type" in w.toString() or "Illegal" in w.toString()
        or "non-existent" in w.toString() or "unavailable" in w.toString()))

    # One file per singleton, so a failure names the file at fault. All are
    # written before the first load: the engine caches directory listings.
    loaders = []
    for module, names in modules.items():
        for name in names:
            main_qml = base / f"Load{module.title()}{name}.qml"
            main_qml.write_text(
                f'import QtQuick\nimport "{(ROOT / module).as_uri()}" as M\n'
                f"QtObject {{ property var loaded: M.{name} }}\n")
            loaders.append((module, name, main_qml))
    # The polkit face round-trips the agent's escaped tab-separated fields.
    polkit_qml = base / "PolkitCheck.qml"
    polkit_qml.write_text(f'''import QtQuick
import "{(ROOT / "services").as_uri()}"
QtObject {{
    property string result
    Component.onCompleted: {{
        const p = PolkitService
        p.handleLine("BEGIN\\t7\\tMount \\\\tUSB\\\\n\\tanesu\\tdrive\\torg.freedesktop.udisks2.filesystem-mount")
        p.handleLine("PROMPT\\t7\\tPassword: \\t0")
        const seen = [p.active, p.message, p.user, p.prompt, p.echo, p.responseRequired].join("|")
        p.agent.connected = true
        p.submit("a\\tb\\\\c")
        result = seen + "#" + p.agent.written.join("")
    }}
}}
''')
    # SafePanel (core/) builds the shell's top-level parts from their files:
    # a broken part must cost only itself, with its error kept and a notice
    # on its screen, while the next part still builds.
    (base / "BrokenPart.qml").write_text("import QtQuick\nQtObject { function escape() {} }\n")
    (base / "GoodPart.qml").write_text("import QtQuick\nQtObject { property var screen; property int answer: 42 }\n")
    safe_qml = base / "SafeCheck.qml"
    safe_qml.write_text(f'''import QtQuick
import "{(ROOT / "core").as_uri()}"
QtObject {{
    property QtObject screen: QtObject {{ objectName: "screen-1" }}
    property SafePanel broken: SafePanel {{
        label: "The broken part"
        source: "{(base / "BrokenPart.qml").as_uri()}"
        properties: ({{ screen: screen }})
        showOnScreen: true
    }}
    property SafePanel good: SafePanel {{
        source: "{(base / "GoodPart.qml").as_uri()}"
        properties: ({{ screen: screen }})
        showOnScreen: true
    }}
    // A binding: the parts build in their own Component.onCompleted.
    readonly property string result: [broken.object === null, broken.error.indexOf("Illegal method name") >= 0,
        broken.notice !== null, good.object ? good.object.answer : -1,
        good.object && good.object.screen ? good.object.screen.objectName : "",
        good.error === "", good.notice === null].join("|")
}}
''')
    # The media ring mirrors the music levels: highest band at the top, the
    # bass at the bottom, both sides alike; nothing is asked of cava while
    # nothing plays.
    ring_qml = base / "RingCheck.qml"
    ring_qml.write_text(f'''import QtQuick
import "{(ROOT / "components").as_uri()}"
import "{(ROOT / "services").as_uri()}"
Item {{
    property string result
    MediaRing {{ id: ring; width: 200; height: 200 }}
    Component.onCompleted: {{
        const levels = []
        for (let i = 0; i < AudioSpectrum.bands; i++) levels.push(i / (AudioSpectrum.bands - 1))
        AudioSpectrum.levels = levels
        result = [ring.levelAt(0), ring.levelAt(24), ring.levelAt(12) === ring.levelAt(36),
            ring.levelAt(5) === ring.levelAt(43), ring.levelAt(12) > ring.levelAt(18),
            AudioSpectrum.users, AudioSpectrum.source === ""].join("|")
    }}
}}
''')
    for module, name, main_qml in loaders:
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(main_qml)))
        instance = component.create()
        errors = [e.toString() for e in component.errors()]
        if instance is None or instance.property("loaded") is None:
            # Errors chain from the loader down to the file at fault; the
            # last ones are the cause ("Type X unavailable" lines lead there).
            causes = [e for e in errors if " unavailable" not in e] or errors or ["no instance"]
            problems.append(f"{module}/{name}.qml did not load: " + "; ".join(causes))
    if not problems:
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(polkit_qml)))
        check = component.create()
        got = check.property("result") if check else "; ".join(e.toString() for e in component.errors())
        want = "true|Mount \tUSB\n|anesu|Password: |false|true#RESPOND\t7\ta\\tb\\\\c\n"
        if got != want:
            problems.append(f"PolkitService round trip: got {got!r}, want {want!r}")
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(safe_qml)))
        check = component.create()
        got = check.property("result") if check else "; ".join(e.toString() for e in component.errors())
        want = "true|true|true|42|screen-1|true|true"
        if got != want:
            problems.append(f"SafePanel isolation: got {got!r}, want {want!r}")
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(ring_qml)))
        check = component.create()
        got = check.property("result") if check else "; ".join(e.toString() for e in component.errors())
        want = "1|0|true|true|true|0|true"
        if got != want:
            problems.append(f"MediaRing levels: got {got!r}, want {want!r}")

        if check:
            check.setVisible(False)

        check_expansion(engine, problems)

        # The display helper is a stub. Simulate a pending status request,
        # then a preview finishing after the user has left the section.
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(ROOT / "panels/SettingsPage.qml")))
        settings = component.createWithInitialProperties({"width": 800, "height": 550})
        if settings is None:
            problems.append(f"Settings could not open: {component.errorString()}")
        else:
            def display_controller():
                app.processEvents()
                return settings.property("displayController")

            if display_controller() is not None:
                problems.append("Displays loaded before visiting its section")
            settings.setProperty("section", "displays")
            for _ in range(200):
                controller = display_controller()
                if controller is not None:
                    break
                QTest.qWait(10)
            if controller is None:
                problems.append("Displays did not load on entry")
            else:
                # The stub leaves the initial status request in flight. A second
                # activation during construction would queue another status read.
                if not controller.property("inFlight") or controller.property("refreshAfter"):
                    problems.append("Displays should issue one initial status query")
                settings.setProperty("advancedOpen", True)
                if not controller.property("showAdvanced"):
                    problems.append("Displays lost the Advanced disclosure binding")
                controller.setProperty("inFlight", True)
                settings.setProperty("section", "appearance")
                if display_controller() is not controller:
                    problems.append("Lost display request on section change")
                controller.setProperty("inFlight", False)
                controller.setProperty("preview", {"state": "preview", "token": "test"})
                if display_controller() is not controller or not controller.property("active"):
                    problems.append("Lost display preview outside its section")
                controller.setProperty("preview", {"state": "idle"})
                if display_controller() is not None:
                    problems.append("Finished display preview retained its controller")
    # Compile every other QML file (the vendored SDDM greeter runs elsewhere).
    files = subprocess.run(["git", "-C", str(ROOT), "ls-files", "*.qml"],
                           capture_output=True, text=True, check=True).stdout.split()
    files = ["shell.qml"] + [f for f in files if not f.startswith("sddm/") and f != "shell.qml"]
    # Compile the same sources as the real-shell probe in the directory
    # layout it creates. The PySide job has no system Qt plugin build, and
    # loading a plugin built for a different Qt here would be unsafe.
    (base / "probe").mkdir()
    (base / "probe/images").symlink_to(ROOT / "picker/images", target_is_directory=True)
    (base / "device-probe").mkdir()
    (base / "device-probe/DeviceWatch.qml").symlink_to(ROOT / "services/DeviceWatch.qml")
    (base / "native/quick").mkdir(parents=True)
    (base / "native/quick/qmldir").write_text("module Minimal.Quick\nDeviceListener 1.0 DeviceListener.qml\n")
    (base / "native/quick/DeviceListener.qml").write_text(obj(
        "signal received(string action); function listen(usb) { return false }"))
    staged = {"native/Images.qml": base / "native/Images.qml",
              "native/Listener.qml": base / "native/Listener.qml",
              "tests/smoke/devices.qml": base / "device-probe/shell.qml",
              "tests/smoke/images.qml": base / "probe/shell.qml"}
    # Qt caches the directory listing on its first import.
    for name, path in staged.items():
        path.write_bytes((ROOT / name).read_bytes())
    for name in files:
        path = staged.get(name, ROOT / name)
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(path)))
        if component.status() != QQmlComponent.Status.Ready:
            errors = [e.toString() for e in component.errors()]
            causes = [e for e in errors if " unavailable" not in e] or errors
            problems.append(f"{name} does not compile: " + "; ".join(causes))
    # Let Component.onCompleted handlers and zero-interval timers run once.
    check_greeter(engine, base, problems)
    QTimer.singleShot(200, app.quit)
    app.exec()

    problems = sorted(set(problems))
    if problems:
        print("QML load test failures (a compile error here means Quickshell starts no shell):", file=sys.stderr)
        print("\n".join("  " + p for p in problems), file=sys.stderr)
        return 1
    total = sum(len(v) for v in modules.values())
    print(f"All {total} core/services singletons load and {len(files)} QML files compile.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
