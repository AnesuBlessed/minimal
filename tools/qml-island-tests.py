#!/usr/bin/env python3
"""Offscreen Qt tests for Island state logic; requires PySide6-Essentials.

Quickshell and services are replaced by small local QML stubs, so this checks
bindings and page construction, not rendering or desktop integration.
"""
import os
import shutil
import tempfile
from pathlib import Path

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_BACKEND", "software")
from PySide6.QtCore import QObject, QPointF, QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine
from PySide6.QtQuick import QQuickItem, QQuickWindow  # register visual item wrappers
from PySide6.QtTest import QTest

root = Path(__file__).resolve().parents[1]
app = QGuiApplication([])

with tempfile.TemporaryDirectory(prefix="zenith-qml-") as temp:
    base = Path(temp)
    for folder in ("island", "panels", "core", "services", "components"):
        (base / folder).mkdir()
    for src in ("island/IslandDormant.qml", "island/IslandRestItem.qml", "island/IslandHover.qml",
                "island/IslandHoverItem.qml", "components/CompactStatus.qml", "components/StatusDot.qml",
                "components/ControlTile.qml",
                "panels/InsightCenter.qml", "panels/SessionPage.qml"):
        shutil.copy(root / src, base / src)

    def write(path, text):
        (base / path).write_text(text)

    def singleton(folder, name, body):
        with (base / folder / "qmldir").open("a") as f:
            f.write(f"singleton {name} 1.0 {name}.qml\n")
        write(f"{folder}/{name}.qml", "pragma Singleton\nimport QtQuick\nQtObject {\n" + body + "\n}\n")

    singleton("core", "Config", '''
        property QtObject island: QtObject {
            property var restItemOrder: ["PowerProfile", "Weather"]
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
        property QtObject appearance: QtObject { property string fontFamily: "Sans"; property string monoFontFamily: "Monospace" }
    ''')
    singleton("core", "Theme", '''
        property int space1: 4; property int space2: 8; property int space3: 12
        property int space4: 16; property int space5: 24
        property int textBody: 13; property int textSmall: 11; property int textTitle: 20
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
    ''')
    singleton("core", "Animations", 'property int fast: 0; property int normal: 0; property int emphasizedEase: Easing.Linear')
    singleton("core", "ShellState", 'property string time: "12:00"; property string dateLabel: "Wednesday, 30 Dec"')
    singleton("services", "SessionService", """
        property bool executing: false
        property bool available: true
        property string actionError: ""
        property string scheduled: ""
        function refresh() { }
        function isAvailable(action) { return available }
        function schedule(action) { scheduled = action; return available }
    """)
    singleton("services", "WeatherService", 'property bool available: true; property string icon: "W"')
    singleton("services", "MediaService", 'property bool hoverVisible: true; property bool playing: true; property bool paused: false; property string artwork: ""; property string title: "A long track title"; property string artist: "Artist"')
    singleton("services", "AudioService", 'property bool available: true; property bool muted: false; property int volumePercent: 100')
    singleton("services", "NetworkService", 'property bool available: true; property bool connected: true; property bool wifiConnected: true; property bool ethernetConnected: false; property int signalPercent: 100; property string icon: "N"')
    singleton("services", "BluetoothService", 'property bool available: true; property bool connected: true; property string icon: "B"')
    singleton("services", "IdleService", 'property bool inhibited: false')
    singleton("services", "HyprlandService", 'property var occupiedWorkspaces: []; property var urgentWorkspaces: []')
    singleton("services", "CaptureService", 'property bool recording: false')
    singleton("services", "PowerProfileService", 'property string icon: "P"; property string profileName: "Balanced"')
    singleton("services", "BatteryService", 'property bool available: true; property string icon: "B"; property int percentageInt: 100; property bool onBattery: true')
    write("components/RecordingDot.qml", 'import QtQuick\nItem { property bool active; property int dotSize }')
    (base / "Quickshell/Widgets").mkdir(parents=True)
    write("Quickshell/Widgets/qmldir", "module Quickshell.Widgets\nClippingRectangle 1.0 ClippingRectangle.qml\n")
    write("Quickshell/Widgets/ClippingRectangle.qml", "import QtQuick\nRectangle { clip: true }\n")
    for name in ("Weather", "Calendar", "Media", "System", "Battery"):
        write(f"panels/{name}Page.qml", 'import QtQuick\nItem { }')

    # Harness files are written before the engine starts: Qt caches directory
    # listings, and a file added later fails with "File name case mismatch".
    # Bindings must follow the persisted order and availability, including an empty order.
    write("island/DormantHarness.qml", '''
        import QtQuick
        import "../core"
        import "../services"
        IslandDormant {
            width: 300; height: 28
            function setOrder(items) { Config.island.restItemOrder = items }
            function setWeather(available) { WeatherService.available = available }
            function setScales(value) { Config.island.restTextScale = value; Config.island.restIconScale = value }
            function resetItems() { Config.island.restItemOrder = ["PowerProfile", "Weather"]; WeatherService.available = true }
        }
    ''')
    write("island/HoverHarness.qml", '''
        import QtQuick
        import "../core"
        IslandHover {
            width: 470; height: 54
            monitor: ({ activeWorkspace: { id: 1 } })
            function setScales(value) { Config.island.hoverTextScale = value; Config.island.hoverIconScale = value }
        }
    ''')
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
    write("island/Driver.qml", '''
        import QtQuick
        DormantHarness {
            Component.onCompleted: {
                if (leftDisplayOrder[0] !== "PowerProfile" || rightDisplayOrder[0] !== "Weather") throw Error("default order")
                setOrder(["Weather", "PowerProfile"])
                if (leftDisplayOrder[0] !== "Weather" || rightDisplayOrder[0] !== "PowerProfile") throw Error("reordered")
                setWeather(false)
                if (leftDisplayOrder.length !== 0 || rightDisplayOrder[0] !== "PowerProfile") throw Error("weather unavailable")
                setOrder([])
                if (leftDisplayOrder.length !== 0 || rightDisplayOrder.length !== 0) throw Error("empty order")
                passed = true
            }
            property bool passed: false
        }
    ''')
    engine = QQmlEngine()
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

    for page in ("weather", "calendar", "media-center", "system", "battery"):
        obj = make("panels/InsightCenter.qml", {"selectedPage": page, "width": 700, "height": 260})
        loader = obj.findChild(QObject, "page-" + page)
        assert loader is not None and loader.property("active") and loader.property("item") is not None, page
        weather = obj.findChild(QObject, "page-weather")
        assert page == "weather" or not weather.property("active"), page
        obj.setProperty("selectedPage", "calendar")
        app.processEvents()
        assert obj.findChild(QObject, "page-calendar").property("item") is not None
        obj.setProperty("visible", False)

    # Bindings must follow the persisted order and availability, including an empty order.
    obj = make("island/DormantHarness.qml", {})
    obj = make("island/Driver.qml", {})
    assert obj.property("passed"), "dormant item behavior"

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
    def find_visual(item, name):
        if item.objectName() == name:
            return item
        for child in item.childItems():
            result = find_visual(child, name)
            if result is not None:
                return result
        return None

    hover = make("island/HoverHarness.qml", {})
    window = QQuickWindow()
    window.resize(900, 150)
    hover.setParentItem(window.contentItem())
    window.show()
    hover.setScales(1.3)
    QTest.qWait(50)  # let Qt Quick polish RowLayout geometry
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
    tile = make("components/ControlTile.qml", {"width": 230, "height": 52, "icon": "󰃜"})
    tile.setParentItem(window.contentItem())
    QTest.qWait(50)
    icon = find_visual(tile, "control-tile-icon")
    box = find_visual(tile, "control-tile-icon-box")
    assert icon is not None and box is not None
    for glyph in ("󰃜", "󰂚"):
        tile.setProperty("icon", glyph)
        QTest.qWait(30)
        centre = icon.mapToItem(box, QPointF(icon.width() / 2, icon.height() / 2))
        assert abs(centre.x() - box.width() / 2) <= 0.51, (glyph, centre.x(), box.width())
        assert abs(centre.y() - box.height() / 2) <= 0.51, (glyph, centre.y(), box.height())
        if glyph == "󰃜":
            right = icon.mapToItem(box, QPointF(icon.width() / 2 + 4, icon.height() / 2))
            assert right.x() < centre.x() and abs(right.y() - centre.y()) > 0.1, "moon should be mirrored and tilted"
    session = make("panels/SessionHarness.qml", {})
    session.setParentItem(window.contentItem())
    QTest.qWait(50)
    assert session.property("currentIndex") == -1, "session page must not arm an action on open"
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
    print("Offscreen Island, Control Center and session action tests passed.")
