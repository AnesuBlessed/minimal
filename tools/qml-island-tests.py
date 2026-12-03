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
from PySide6.QtCore import QObject, QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine

root = Path(__file__).resolve().parents[1]
app = QGuiApplication([])

with tempfile.TemporaryDirectory(prefix="zenith-qml-") as temp:
    base = Path(temp)
    for folder in ("island", "panels", "core", "services", "components"):
        (base / folder).mkdir()
    for src in ("island/IslandDormant.qml", "island/IslandRestItem.qml", "panels/InsightCenter.qml"):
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
            property bool expandedItemBordersEnabled: true
            function expandedPixelSize(base: real, icon: bool): int { return base }
        }
        property QtObject weather: QtObject { property bool enabled: true }
        property QtObject insights: QtObject { property int pageTransition: 0 }
        property QtObject appearance: QtObject { property string fontFamily: "Sans"; property string monoFontFamily: "Monospace" }
    ''')
    singleton("core", "Theme", '''
        property int space1: 4; property int space2: 8
        property int radiusSmall: 4; property int radiusMedium: 8
        property color surfaceText: "white"; property color surfaceVariantText: "gray"
        property color primary: "blue"; property color tertiary: "green"
        property color warning: "orange"; property color success: "green"
        property color primaryContainer: "navy"; property color primaryContainerText: "white"
        property color surfaceContainerHigh: "gray"; property color outlineVariant: "gray"
    ''')
    singleton("core", "Animations", 'property int fast: 0; property int emphasizedEase: Easing.Linear')
    singleton("core", "ShellState", 'property string time: "12:00"')
    singleton("services", "WeatherService", 'property bool available: true; property string icon: "W"')
    singleton("services", "CaptureService", 'property bool recording: false')
    singleton("services", "PowerProfileService", 'property string icon: "P"; property string profileName: "Balanced"')
    singleton("services", "BatteryService", 'property bool available: true')
    write("components/RecordingDot.qml", 'import QtQuick\nItem { property bool active; property int dotSize }')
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
        }
    ''')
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
    print("Offscreen Island binding tests passed.")
