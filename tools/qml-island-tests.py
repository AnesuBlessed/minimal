#!/usr/bin/env python3
"""Offscreen Qt tests for Island state logic; requires PySide6-Essentials.

Quickshell and services are replaced by small local QML stubs, so this checks
bindings and page construction, not rendering or desktop integration.
"""
import math
import os
import shutil
import tempfile
from pathlib import Path

# Force offscreen: inheriting a live Wayland session leaks pointer and
# keyboard state (and needs a compositor) into these deterministic tests.
os.environ["QT_QPA_PLATFORM"] = "offscreen"
os.environ["QT_QUICK_BACKEND"] = "software"
from PySide6.QtCore import QObject, QPoint, QPointF, Qt, QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine
from PySide6.QtQuick import QQuickWindow  # register visual item wrappers
from PySide6.QtTest import QSignalSpy, QTest

root = Path(__file__).resolve().parents[1]
app = QGuiApplication([])

with tempfile.TemporaryDirectory(prefix="minimal-qml-") as temp:
    base = Path(temp)
    for folder in ("island", "panels", "core", "services", "components", "assets/fonts"):
        (base / folder).mkdir(parents=True)
    for src in ("island/IslandDormant.qml", "island/IslandHover.qml",
                "island/IslandHoverItem.qml", "components/CompactStatus.qml", "components/StatusDot.qml",
                "components/MediaArtwork.qml", "components/ControlTile.qml", "components/IslandScrollBar.qml",
                "core/FrostedCard.qml",
                "panels/InsightCenter.qml", "panels/SessionPage.qml",
                "panels/Dashboard.qml", "panels/DashboardQuickStrip.qml",
                "services/Greetings.js",
                "core/Icons.qml", "assets/fonts/lucide-shell.ttf"):
        shutil.copy(root / src, base / src)
    with (base / "core" / "qmldir").open("a") as f:
        f.write("singleton Icons 1.0 Icons.qml\n")

    def write(path, text):
        (base / path).write_text(text)

    def singleton(folder, name, body):
        with (base / folder / "qmldir").open("a") as f:
            f.write(f"singleton {name} 1.0 {name}.qml\n")
        write(f"{folder}/{name}.qml", "pragma Singleton\nimport QtQuick\nQtObject {\n" + body + "\n}\n")

    singleton("core", "Config", '''
        property QtObject island: QtObject {
            property real restItemSpacing: 6
            property real restIconScale: 1
            property real restTextScale: 1
            property real hoverIconScale: 1
            property real hoverTextScale: 1
            property real hoverContentScale: Math.max(hoverIconScale, hoverTextScale)
            property int hoverItemSpacing: 8
            property int hoverEdgePadding: 24
            property int hoverWidth: 470
            property int hoverHeight: 54
            property var hoverItemOrder: ["Workspaces", "Clock", "Media", "Audio", "Network", "Bluetooth", "KeepAwake", "Battery"]
            property bool expandedItemBordersEnabled: true
            function expandedPixelSize(base: real, icon: bool): int { return base }
        }
        property QtObject weather: QtObject { property bool enabled: true }
        property QtObject insights: QtObject { property int pageTransition: 0 }
        property QtObject dashboard: QtObject {
            property bool showHero: true
            property bool showMedia: true
            property bool showSystem: true
            property bool showQuickStrip: false
        }
        property QtObject appearance: QtObject { property string fontFamily: "Sans"; property string monoFontFamily: "Monospace"; property bool reducedMotion: true }
    ''')
    singleton("core", "Theme", '''
        property int space1: 4; property int space2: 8; property int space3: 12
        property int space4: 16; property int space5: 24
        property int textBody: 14; property int textSmall: 12; property int textTitle: 18; property int textCaption: 11
        property int iconSmall: 15; property int iconMedium: 20
        property color outline: "gray"; property color surface: "black"; property color secondary: "gray"
        property int radiusSmall: 4; property int radiusMedium: 8; property int radiusLarge: 16
        property bool dark: true; property color surfaceContainer: "black"
        property color surfaceText: "white"; property color surfaceVariantText: "gray"
        property color primary: "blue"; property color tertiary: "green"
        property color warning: "orange"; property color success: "green"; property color error: "red"
        property color primaryContainer: "navy"; property color primaryContainerText: "white"
        property color surfaceContainerHigh: "gray"; property color surfaceContainerLow: "black"
        property color outlineVariant: "gray"; property color primaryText: "white"
        property color hairline: "#20ffffff"; property color fillSubtle: "#0affffff"
        property color fillHover: "#14ffffff"; property color fillSelected: "#24ffffff"
        property color track: "#1fffffff"
    ''')
    singleton("core", "Typefaces", 'property string numeral: "Sans"; property string heading: "Sans"; property string headingSemiBold: "Sans"; property string soft: "Sans"; property string softMedium: "Sans"')
    singleton("core", "Animations", 'property int fast: 0; property int normal: 0; property int large: 0; property int standardEase: Easing.Linear; property int emphasizedEase: Easing.Linear')
    singleton("core", "ShellState", 'property date now: new Date(2026, 11, 30, 19, 5); property string time: "12:00"; property string dateLabel: "Wednesday, 30 Dec"')
    singleton("services", "SystemService", 'property string uptimeLabel: "3h 12m"; property string userName: "anesu"')
    singleton("services", "SessionService", """
        property bool executing: false
        property bool available: true
        property string actionError: ""
        property string scheduled: ""
        function refresh() { }
        function isAvailable(action) { return available }
        function schedule(action) { scheduled = action; return available }
    """)
    singleton("services", "WeatherService", 'property bool available: true; property string icon: "W"; property string temperatureLabel: "24°"; property int weatherCode: 2; property var hourlyForecast: []')
    singleton("services", "MediaService", 'property bool hoverVisible: true; property bool playing: true; property bool paused: false; property string artwork: ""; property string title: "A long track title"; property string artist: "Artist"')
    singleton("services", "AudioService", 'property bool available: true; property bool muted: false; property int volumePercent: 100; property bool microphoneInUse: false; property var microphoneUsers: []')
    # The REAL AudioSpectrum service (not a stub): the resting-bars
    # freeze on a real login survived changes tested against a stub
    # generator, so the harness must fail if the actual file's timer
    # or hold math ever stops producing levels.
    with (base / "services" / "qmldir").open("a") as f:
        f.write("singleton AudioSpectrum 1.0 AudioSpectrum.qml\n")
    shutil.copy(root / "services/AudioSpectrum.qml",
                base / "services/AudioSpectrum.qml")
    singleton("services", "NetworkService", 'property bool available: true; property bool connected: true; property bool wifiConnected: true; property bool ethernetConnected: false; property int signalPercent: 100; property string icon: "N"; property string connectionName: "Lab"')
    singleton("services", "BluetoothService", 'property bool available: true; property bool connected: true; property string icon: "B"; property string statusLabel: "On"')
    singleton("services", "BrightnessService", 'property bool available: true; property int percentage: 60')
    singleton("services", "WallpaperService", 'property string currentName: "Lab"')
    singleton("services", "IdleService", 'property bool inhibited: false')
    singleton("services", "HyprlandService", 'property var occupiedWorkspaces: []; property var urgentWorkspaces: []')
    singleton("services", "CaptureService", 'property bool recording: false; property string elapsedLabel: "0:42"; property int countdownRemaining: 0; property int cancels: 0; function cancelCountdown() { cancels++; countdownRemaining = 0; return true }')
    singleton("services", "NotificationService", 'property bool doNotDisturb: false')
    singleton("services", "PowerProfileService", 'property string icon: "P"; property string profileName: "Balanced"; property string profileId: "balanced"; property bool available: true; property real visualLevel: 0.5')
    singleton("services", "BatteryService", 'property bool available: true; property string icon: "B"; property int percentageInt: 100; property bool onBattery: true; property bool charging: false; property bool readingValid: true; property bool dischargeMeasured: true')
    write("components/RecordingDot.qml", 'import QtQuick\nItem { property bool active; property int dotSize }')
    (base / "Quickshell/Widgets").mkdir(parents=True)
    write("Quickshell/Widgets/qmldir", "module Quickshell.Widgets\nClippingRectangle 1.0 ClippingRectangle.qml\n")
    write("Quickshell/Widgets/ClippingRectangle.qml", "import QtQuick\nRectangle { clip: true }\n")
    for name in ("Weather", "Calendar", "Media", "System", "Battery", "Power"):
        write(f"panels/{name}Page.qml", 'import QtQuick\nItem { objectName: "stub-%s" }' % name)
    # Switches the BatteryService stub between a laptop and a desktop PC.
    write("panels/BatteryHarness.qml", '''
        import QtQuick
        import "../services"
        Item {
            property bool hasBattery: true
            onHasBatteryChanged: BatteryService.available = hasBattery
        }
    ''')

    # Harness files are written before the engine starts: Qt caches directory
    # listings, and a file added later fails with "File name case mismatch".
    # Bindings must follow the persisted order and availability, including an empty order.
    # The resting Island shows the clock plus one automatically chosen slot.
    write("island/DormantHarness.qml", '''
        import QtQuick
        import "../core"
        import "../services"
        IslandDormant {
            function setMotion(enabled) { Config.appearance.reducedMotion = !enabled }
            width: 300; height: 28
            function setState(recording, playing, battery, onBattery, awake, weather) {
                CaptureService.countdownRemaining = 0
                BatteryService.charging = false
                AudioService.muted = false
                NotificationService.doNotDisturb = false
                CaptureService.recording = recording
                MediaService.playing = playing
                BatteryService.percentageInt = battery
                BatteryService.onBattery = onBattery
                IdleService.inhibited = awake
                WeatherService.available = weather
            }
            function setScales(value) { Config.island.restTextScale = value; Config.island.restIconScale = value }
            function spectrumUsers() { return AudioSpectrum.users }
            function spectrumLevels() { return AudioSpectrum.levels }
            function spectrumPhase() { return AudioSpectrum.phase }
            function setPlaying(value) { MediaService.playing = value }
            function mediaPlaying() { return MediaService.playing }
            function setRootVisible(value) { visible = value }
            function resetItems() { setState(false, true, 100, true, false, true) }
            function setTitle(value) { MediaService.title = value }
        }
    ''')
    write("island/HoverHarness.qml", '''
        import QtQuick
        import "../core"
        import "../services"
        IslandHover {
            width: 470; height: 54
            monitor: ({ activeWorkspace: { id: 1 } })
            function setScales(value) { Config.island.hoverTextScale = value; Config.island.hoverIconScale = value }
            function setArtwork(value) { MediaService.artwork = value }
            function setDevices(value) {
                BatteryService.available = value
                BluetoothService.available = value
                NetworkService.available = value
                MediaService.hoverVisible = value
            }
            function setAwake(value) { IdleService.inhibited = value }
        }
    ''')
    write("core/IconsProbe.qml", 'import QtQuick\nQtObject { property string moon: Icons.moon; property string bell: Icons.bell }\n')
    for card in ("HeroRow", "MediaCard", "SystemCard"):
        write(f"panels/Dashboard{card}.qml", "import QtQuick\nItem { signal pageRequested(string page) }")
    write("panels/StripHarness.qml", """
        import QtQuick
        import "../core"
        import "../services"
        Dashboard {
            width: 850; height: 360
            property string requested: ""
            onPageRequested: page => requested = page
            function showStrip(enabled) { Config.dashboard.showQuickStrip = enabled }
            function changeVolume(value) {
                AudioService.muted = false
                AudioService.volumePercent = value
            }
            function changePanel(available) { BrightnessService.available = available }
        }
    """)
    write("panels/SessionHarness.qml", """
        import QtQuick
        import "../services"
        SessionPage {
            width: 720; height: 420
            property int dismissals: 0
            onDismissRequested: dismissals++
            function setAvailable(value) { SessionService.available = value }
            function scheduled() { return SessionService.scheduled }
        }
    """)
    # Invoke through a QML test driver, avoiding Python conversion of QJSValue arrays.
    # Slot priority: countdown > recording > critical battery > media >
    # charging notice > low battery > weather > none. Keep awake, mute and
    # Do Not Disturb live in the tray, not the slot.
    write("island/Driver.qml", '''
        import QtQuick
        import "../services"
        DormantHarness {
            function expect(kind, label) { if (slotKind !== kind) throw Error(label + ": got " + slotKind) }
            Component.onCompleted: {
                setState(true, true, 5, true, true, true); expect("recording", "recording wins")
                CaptureService.countdownRemaining = 3; expect("countdown", "countdown beats recording")
                setState(false, true, 5, true, true, true); expect("battery", "critical battery before media")
                setState(false, true, 15, true, true, true); expect("media", "media before low battery")
                setState(false, false, 20, true, true, true); expect("battery", "low battery")
                setState(false, false, 20, false, true, true); expect("weather", "charging is not low")
                // Desktop boards can report a phantom battery stuck low, and
                // UPower lists 0% before the charge is known: neither is low.
                setState(false, false, 5, true, true, true); BatteryService.dischargeMeasured = false
                expect("weather", "phantom battery"); BatteryService.dischargeMeasured = true
                BatteryService.readingValid = false; expect("weather", "unknown charge")
                BatteryService.readingValid = true; setState(false, false, 20, false, true, true)
                function trayKeys() { return trayItems.map(item => item.key).join(",") }
                if (trayKeys() !== "awake") throw Error("keep awake in tray: " + trayKeys())
                AudioService.muted = true; NotificationService.doNotDisturb = true
                if (trayKeys() !== "muted,dnd,awake") throw Error("tray order: " + trayKeys())
                setState(false, false, 21, true, false, true); expect("weather", "weather fallback")
                if (trayVisible) throw Error("empty tray visible")
                chargingNotice = true; BatteryService.charging = true
                expect("charging", "charging notice")
                setState(false, true, 50, false, false, true); chargingNotice = true; BatteryService.charging = true
                expect("media", "media before charging notice")
                setState(false, false, 100, true, false, false); expect("", "clock only")
                if (slotVisible) throw Error("idle slot visible")
                // Rain due within three hours, while it is dry now.
                const dry = { code: 2, precipitation: 10 }
                const rain = hour => ({ time: hour, code: 61, precipitation: 70 })
                let soon = upcomingPrecipitation([dry, dry, rain("16:00")], 2)
                if (!soon || soon.label !== "Rain" || soon.time !== "16:00") throw Error("rain soon")
                if (upcomingPrecipitation([dry, dry, rain("16:00")], 61) !== null) throw Error("already raining")
                if (upcomingPrecipitation([dry, dry, dry, dry, rain("18:00")], 2) !== null) throw Error("too far ahead")
                soon = upcomingPrecipitation([dry, { time: "15:00", code: 95, precipitation: 80 }], 2)
                if (!soon || soon.label !== "Storm") throw Error("storm")
                if (upcomingPrecipitation([dry, { time: "15:00", code: 61, precipitation: 30 }], 2) !== null)
                    throw Error("unlikely rain")
                // An app recording the microphone adds a dot before the clock,
                // whatever the slot shows; it goes away with the recording.
                const widthBefore = naturalContentWidth
                AudioService.microphoneUsers = ["Brave"]; AudioService.microphoneInUse = true
                if (!micVisible || naturalContentWidth <= widthBefore) throw Error("microphone dot")
                AudioService.microphoneInUse = false; AudioService.microphoneUsers = []
                if (micVisible || naturalContentWidth !== widthBefore) throw Error("microphone dot stays")
                resetItems()
                passed = true
            }
            property bool passed: false
        }
    ''')
    engine = QQmlEngine()
    write("components/ScrollHarness.qml", """import QtQuick
import QtQuick.Templates as T
Flickable {
    width: 120; height: 120
    contentHeight: 120
    boundsBehavior: Flickable.StopAtBounds
    T.ScrollBar.vertical: IslandScrollBar { objectName: "bar" }
}
""")
    engine.addImportPath(str(base))
    # Every test object stays alive (parented here) until the engine goes
    # away; deferred deletes between cases removed live objects on Qt 6.12.
    keep_alive = QObject()
    def make(path, initial):
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(base / path)))
        if component.isError():
            raise AssertionError(component.errorString())
        obj = component.createWithInitialProperties(initial)
        if obj is None:
            raise AssertionError(component.errorString())
        # Unparented objects may otherwise be collected by the QML engine's
        # incremental garbage collector while Python still uses them.
        QQmlEngine.setObjectOwnership(obj, QQmlEngine.ObjectOwnership.CppOwnership)
        obj.setParent(keep_alive)
        app.processEvents()
        return obj

    def loaded_tab(panel, name):
        loader = panel.findChild(QObject, "page-" + name)
        assert loader is not None and loader.property("active"), name
        for _ in range(200):
            if loader.property("item") is not None:
                return loader
            QTest.qWait(10)
        raise AssertionError(f"Timed out loading {name}")

    for page in ("weather", "calendar", "media-center", "system", "battery"):
        obj = make("panels/InsightCenter.qml", {"selectedPage": page, "width": 700, "height": 260})
        loader = loaded_tab(obj, page)
        assert loader.property("asynchronous")
        for other in ("weather", "calendar", "media-center", "system", "battery"):
            if other != page:
                assert obj.findChild(QObject, "page-" + other).property("item") is None, other
        # Rapid changes must not revive a cancelled tab after the last click.
        obj.setProperty("selectedPage", "system")
        obj.setProperty("selectedPage", "weather")
        obj.setProperty("selectedPage", "calendar")
        loaded_tab(obj, "calendar")
        for cancelled in ("system", "weather"):
            assert obj.findChild(QObject, "page-" + cancelled).property("item") is None
        if page != "calendar":
            assert loader.property("item") is None, page
        obj.setProperty("visible", False)

    # Without a battery (a desktop PC) the Battery tab is the Power page.
    battery_harness = make("panels/BatteryHarness.qml", {})
    for has_battery, stub in ((False, "stub-Power"), (True, "stub-Battery")):
        battery_harness.setProperty("hasBattery", has_battery)
        app.processEvents()
        obj = make("panels/InsightCenter.qml", {"selectedPage": "battery", "width": 700, "height": 260})
        item = loaded_tab(obj, "battery").property("item")
        assert item is not None and item.objectName() == stub, (has_battery, item and item.objectName())
        label = obj.property("pages").property(4).property("label").toString()
        assert label == ("Battery" if has_battery else "Power"), label
        obj.setProperty("visible", False)

    obj = make("island/DormantHarness.qml", {})
    obj = make("island/Driver.qml", {})
    assert obj.property("passed"), "smart slot priority"

    rest = make("island/DormantHarness.qml", {"width": 150, "height": 28})
    rest.resetItems()
    rest.setScales(1.3)
    app.processEvents()
    for width, height in ((150, 28), (320, 60), (90, 18)):
        rest.setProperty("width", width)
        rest.setProperty("height", height)
        app.processEvents()
        scale = rest.property("fitScale")
        assert 0 < scale <= 1, scale
        assert rest.property("naturalContentWidth") * scale <= max(0, width - 16) + 0.1
        assert rest.property("naturalContentHeight") * scale <= max(0, height - 4) + 0.1
    # A long track title elides inside the resting width instead of shrinking
    # the clock: the Island keeps its normal scale.
    rest.setScales(1.0)
    rest.setTitle("An extremely long track title that would never fit in the Island")
    rest.setProperty("width", 214)
    rest.setProperty("height", 28)
    app.processEvents()
    assert rest.property("slotKind") == "media"
    assert rest.property("fitScale") > 0.99, rest.property("fitScale")
    def find_visual(item, name):
        if item.objectName() == name:
            return item
        for child in item.childItems():
            result = find_visual(child, name)
            if result is not None:
                return result
        return None

    bars = find_visual(rest, "rest-media-bars")
    assert bars
    rest.setMotion(True)
    QTest.qWait(160)
    assert bars.property("animate") and rest.property("spectrumHolding")
    # The real generator must actually run while held: phase advances
    # and levels leave zero. (A dead timer here is exactly the
    # real-login freeze the stub generator could not catch.)
    def live_levels():
        return list(rest.spectrumLevels().toVariant())

    phase_before = rest.spectrumPhase()
    QTest.qWait(300)
    assert rest.spectrumPhase() > phase_before, (
        phase_before, rest.spectrumPhase(), rest.spectrumUsers())
    assert max(live_levels()) > 0.05
    # Each bar's level is its spectrum third's peak mapped into
    # [0.15, 1], computed from the live levels (they move every tick,
    # so compare with a small retry tolerance). A stale binding to a
    # removed property yielded NaN levels and invisible bars while
    # every other assertion still passed.
    bar_items = []
    def collect_bars(item):
        if item.property("level") is not None and item.property("index") is not None:
            bar_items.append(item)
        for child in item.childItems():
            collect_bars(child)
    collect_bars(bars)
    bar_items.sort(key=lambda b: b.property("index"))
    assert [b.property("index") for b in bar_items] == [0, 1, 2], bar_items
    def expected_bars():
        levels = live_levels()
        third = max(1, len(levels) // 3)
        return [min(1, 0.15 + 0.85 * max(levels[i * third:(i + 1) * third] or [0]))
                for i in range(3)]

    for _ in range(15):
        if all(item.property("level") is not None
               and math.isfinite(item.property("level"))
               and abs(item.property("level") - want) < 0.03
               for item, want in zip(bar_items, expected_bars())):
            break
        QTest.qWait(60)
    else:
        raise AssertionError((
            [item.property("level") for item in bar_items], expected_bars()))
    # Real-lifecycle replication: pause/play toggles flip slotKind
    # (media <-> weather) through the front/back loaders, unloading
    # and reloading the bars instance. The root hold must track every
    # flip, and bar levels must keep changing while the real
    # generator runs. (This is the cycle the simple harness setup
    # above cannot reach: constant playing, one instance.)
    def wait_until(predicate, what):
        for _ in range(30):
            if predicate():
                return
            QTest.qWait(50)
        raise AssertionError(what)

    def current_levels():
        items = []
        def collect(item):
            if item.property("level") is not None and item.property("index") is not None:
                items.append(item)
            for child in item.childItems():
                collect(child)
        collect(find_visual(rest, "rest-media-bars") or bars)
        items.sort(key=lambda b: b.property("index"))
        return [b.property("level") for b in items]

    held_users = rest.spectrumUsers()
    assert held_users >= 1
    first_levels = current_levels()
    QTest.qWait(350)
    second_levels = current_levels()
    assert len(first_levels) == 3 and any(
        abs(a - b) > 0.01 for a, b in zip(first_levels, second_levels)), \
        (first_levels, second_levels)
    for _ in range(2):
        rest.setPlaying(False)
        wait_until(lambda: not rest.property("spectrumHolding"), "hold released on pause")
        assert rest.spectrumUsers() < held_users
        rest.setPlaying(True)
        wait_until(lambda: rest.property("spectrumHolding"), "hold reacquired on play")
        assert rest.spectrumUsers() >= held_users
        bars = find_visual(rest, "rest-media-bars") or bars
        assert bars.property("animate")
    # A second dormant instance (preview/notification copies in the
    # real shell) shares the spectrum count without disturbing ours.
    other = make("island/DormantHarness.qml", {})
    wait_until(lambda: rest.spectrumUsers() >= held_users + 1, "second instance acquired")
    other.setProperty("enabled", False)
    wait_until(lambda: rest.spectrumUsers() <= held_users, "second instance released")

    # The bars follow the real spectrum: the hold lives on the island
    # root (spectrumHolding), acquired while the media slot wants it
    # and released the moment any gate closes. Other dormant instances
    # share this engine's spectrum, so assert this instance's hold
    # exactly and the shared user count per gate cycle: it must drop
    # when the gate closes and rise again when it reopens. Re-find the
    # bars per cycle (a layer unload replaces the instance) and poll
    # briefly for the bindings to settle.
    def gate_state(item):
        try:
            return item.property("animate"), rest.property("spectrumHolding")
        except RuntimeError:
            return None, None

    def wait_gate(item, want):
        for _ in range(12):
            if gate_state(item) == (want, want):
                return True
            QTest.qWait(50)
        return gate_state(item) == (want, want)

    assert rest.spectrumUsers() >= 1, "resting bars must hold AudioSpectrum while animating"
    # The visible gate runs last and asserts only the release direction:
    # these harness items are window-less (parented to a plain QObject),
    # and Qt does not restore their effective visibility after a
    # false->true toggle, so a resume assertion there cannot pass in
    # this harness (verified diagnostically). Resume after gating is
    # asserted on motionVisible/enabled, which share the same binding
    # and updateSpectrumHold path.
    for gate, resume in (("motionVisible", True), ("enabled", True), ("visible", False)):
        bars = find_visual(rest, "rest-media-bars") or bars
        before = rest.spectrumUsers()
        if gate == "visible":
            rest.setRootVisible(False)
        else:
            rest.setProperty(gate, False)
        settled = wait_gate(bars, False)
        released = rest.spectrumUsers()
        assert settled and released < before, \
            f"{gate} off: state={gate_state(bars)} users={released} before={before}"
        if gate == "visible":
            rest.setRootVisible(True)
        else:
            rest.setProperty(gate, True)
        if resume:
            settled = wait_gate(bars, True)
            assert settled and rest.spectrumUsers() > released, \
                f"{gate} on: state={gate_state(bars)} users={rest.spectrumUsers()} released={released} " \
                f"rootVisible={rest.property('visible')} motionVisible={rest.property('motionVisible')} " \
                f"enabled={rest.property('enabled')} barsVisible={bars.property('visible')} " \
                f"playing={rest.mediaPlaying()}"

    hover = make("island/HoverHarness.qml", {})
    window = QQuickWindow()
    window.resize(900, 150)
    viewport = make("components/ScrollHarness.qml", {})
    viewport.setParentItem(window.contentItem())
    window.show()
    QTest.qWait(40)
    bar = viewport.findChild(QObject, "bar")
    assert bar is not None and not bar.property("visible"), "scrollbar on a fitting page"
    viewport.setProperty("contentHeight", 480)
    QTest.qWait(30)
    assert bar.property("visible") and bar.property("size") == 0.25
    assert bar.property("width") == 6 and bar.property("x") == 114
    QTest.mousePress(window, Qt.LeftButton, Qt.NoModifier, QPoint(117, 14))
    QTest.mouseMove(window, QPoint(117, 78))
    QTest.mouseRelease(window, Qt.LeftButton, Qt.NoModifier, QPoint(117, 78))
    assert viewport.property("contentY") > 120, "dragging the thumb must scroll the page"
    viewport.setProperty("contentHeight", 0)
    QTest.qWait(30)
    assert not bar.property("visible"), "scrollbar on an empty page"
    viewport.setVisible(False)
    hover.setParentItem(window.contentItem())
    hover.setScales(1.3)
    QTest.qWait(50)  # let Qt Quick polish RowLayout geometry
    # Artwork starts hidden until the first image loads. Gate the source
    # independently of the Image's own visibility.
    artwork = find_visual(hover, "hover-media-artwork")
    cover = base / "cover.ppm"
    cover.write_bytes(b"P6\n1 1\n255\nabc")
    art = make("components/MediaArtwork.qml", {"width": 128, "height": 128,
                                               "artworkSource": QUrl.fromLocalFile(str(cover))})
    for backdrop in (False, True, False):
        art.setProperty("atmospheric", backdrop)
        # The first async file read can load all installed image plugins.
        # This is a rendering-state assertion, independent of disk warmth.
        if not art.property("ready"):
            loaded = QSignalSpy(art.readyChanged)
            assert loaded.wait(5000), f"cover did not load with atmospheric={backdrop}"
        assert art.property("ready"), "cover signalled a change without becoming ready"
        QTest.qWait(35)
        assert (find_visual(art, "media-cover-blur") is not None) == backdrop, backdrop
    art.setProperty("atmospheric", True)
    art.setProperty("active", False)
    app.processEvents()
    assert find_visual(art, "media-cover-blur") is None
    hover.setProperty("artworkActive", False)
    hover.setArtwork(cover.as_uri())
    assert artwork.property("source").isEmpty(), "collapsed hover fetched the first cover"
    hover.setProperty("artworkActive", True)
    assert artwork.property("source").toLocalFile() == str(cover)
    hover.setProperty("artworkActive", False)
    assert artwork.property("source").toLocalFile() == str(cover), "lost current cover on close"
    next_cover = base / "next.ppm"
    next_cover.write_bytes(b"P6\n1 1\n255\ndef")
    hover.setArtwork(next_cover.as_uri())
    assert artwork.property("source").isEmpty(), "collapsed hover fetched a new track"
    hover.setProperty("artworkActive", True)
    assert artwork.property("source").toLocalFile() == str(next_cover)
    # Settings shows a disabled, noninteractive copy of the hover Island.
    hover.setEnabled(False)
    hover.setArtwork(cover.as_uri())
    assert artwork.property("source").toLocalFile() == str(cover)
    hover.setEnabled(True)
    hover.setVisible(False)
    assert artwork.property("source").isEmpty()
    hover.setVisible(True)
    assert artwork.property("source").toLocalFile() == str(cover)
    # Availability changes should not recreate unrelated slots or leave
    # artwork, device labels or their bindings alive behind hidden items.
    def slot_content(name):
        slot = find_visual(hover, "hover-item-" + name)
        return slot.childItems()[0].property("item")

    clock = slot_content("Clock")
    assert clock is not None and slot_content("KeepAwake") is None
    for available in (False, True, False, True):
        hover.setDevices(available)
        app.processEvents()
        for device in ("Media", "Network", "Bluetooth", "Battery"):
            assert (slot_content(device) is not None) == available, device
        assert slot_content("Clock") is clock
        image = find_visual(hover, "hover-media-artwork")
        if available:
            assert image.property("source").toLocalFile() == str(cover)
        else:
            assert image is None
    # Keep awake only takes hover space while it is actually on.
    assert not find_visual(hover, "hover-item-KeepAwake").property("visible"), "idle keep-awake shown"
    hover.setAwake(True)
    assert slot_content("KeepAwake") is not None
    QTest.qWait(50)
    for width, height in ((470, 54), (760, 86), (220, 35)):
        hover.setProperty("width", width)
        hover.setProperty("height", height)
        QTest.qWait(50)
        scale = hover.property("fitScale")
        assert 0 < scale <= 1, scale
        fitted = hover.findChild(QObject, "hover-fitted-content")
        assert fitted.property("width") * scale <= width + 0.1
        assert fitted.property("height") * scale <= height + 0.1
        for item in ("Workspaces", "Clock", "Media", "Audio", "Network", "Bluetooth", "KeepAwake", "Battery"):
            child = find_visual(hover, "hover-item-" + item)
            assert child is not None, f"missing {item}"
            assert child.property("width") >= child.property("minimumWidth") - 0.1, (
                item, width, height, child.property("width"), child.property("minimumWidth"),
                child.property("implicitWidth"), hover.property("implicitWidth"), scale)
    icons = make("core/IconsProbe.qml", {})
    moon, bell = icons.property("moon"), icons.property("bell")
    tile = make("components/ControlTile.qml", {"width": 230, "height": 52, "icon": moon})
    tile.setParentItem(window.contentItem())
    QTest.qWait(50)
    icon = find_visual(tile, "control-tile-icon")
    box = find_visual(tile, "control-tile-icon-box")
    assert icon is not None and box is not None
    for glyph in (moon, bell):
        tile.setProperty("icon", glyph)
        QTest.qWait(30)
        centre = icon.mapToItem(box, QPointF(icon.width() / 2, icon.height() / 2))
        assert abs(centre.x() - box.width() / 2) <= 0.51, (glyph, centre.x(), box.width())
        assert abs(centre.y() - box.height() / 2) <= 0.51, (glyph, centre.y(), box.height())
        assert icon.property("width") * icon.property("scale") <= box.width() + 0.1, glyph
    strip = make("panels/StripHarness.qml", {})
    strip.setParentItem(window.contentItem())
    assert find_visual(strip, "quick-audio") is None, "disabled tiles should be unloaded"
    strip.showStrip(True)
    QTest.qWait(40)
    audio = find_visual(strip, "quick-audio")
    network = find_visual(strip, "quick-network")
    audio.forceActiveFocus()
    for volume in (35, 40, 45):
        strip.changeVolume(volume)
        QTest.qWait(20)
        assert find_visual(strip, "quick-audio") is audio and audio.hasActiveFocus()
        assert find_visual(strip, "quick-network") is network
        assert audio.property("modelData").toVariant()["value"] == f"{volume}%"
    for panel in (False, True):
        strip.changePanel(panel)
        QTest.qWait(20)
        assert find_visual(strip, "quick-brightness").isVisible() == panel
        assert find_visual(strip, "quick-wallpaper").isVisible() != panel
    network.activate()
    assert strip.property("requested") == "control-center"
    strip.showStrip(False)
    QTest.qWait(20)
    assert find_visual(strip, "quick-audio") is None
    strip.setVisible(False)
    session = make("panels/SessionHarness.qml", {})
    session.setParentItem(window.contentItem())
    QTest.qWait(50)
    assert session.property("currentIndex") == -1, "session page must not arm an action on open"
    # The greeting follows the clock and the user name (services/Greetings.js:
    # Wednesday 30 December, 19:05 is evening line (364 + 21) % 9 = 7);
    # details show the uptime.
    assert session.property("greeting") == "The day is done, Anesu", session.property("greeting")
    assert session.property("sessionDetails").startswith("Up 3h 12m"), session.property("sessionDetails")
    session.setAvailable(False)
    session.requestAction(0)
    assert session.scheduled() == "" and session.property("dismissals") == 0
    session.setAvailable(True)
    for index, action in enumerate(("lock", "suspend", "hibernate", "logout", "reboot", "shutdown")):
        session.requestAction(index)
        if index >= 2:
            assert session.property("confirmationVisible")
            assert session.property("confirmationAction") == action
            before = session.scheduled()
            session.chooseConfirmation(False)
            assert session.scheduled() == before and not session.property("confirmationVisible")
            session.requestAction(index)
            session.chooseConfirmation(True)
        assert session.scheduled() == action, action
        assert session.property("dismissals") == index + 1
    # A second press on the armed key confirms; arrows step and disarm.
    session.cancelConfirmation()
    session.requestAction(5)
    assert session.property("confirmationVisible")
    session.moveSelection(-1)
    assert not session.property("confirmationVisible") and session.property("currentIndex") == 4
    session.requestAction(4)
    session.requestAction(4)
    assert session.scheduled() == "reboot" and session.property("dismissals") == 7
    session.moveSelection(1)
    session.moveSelection(1)
    assert session.property("currentIndex") == 0, "selection wraps around"
    print("Offscreen Island, Control Center and session action tests passed.")
