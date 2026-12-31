#!/usr/bin/env python3
"""Regression checks for the developer-only QML inventory."""
import runpy
from pathlib import Path

module = runpy.run_path(str(Path(__file__).with_name("island-inventory.py")))
scan, ungated = module["scan"], module["ungated_timers"]

row = scan("""
    // Timer { running: true; repeat: true }
    property string demo: "Loader { Image {} }"
    /* Timer { } Process {} */
    Timer { running: true; repeat: true } Timer { running: true }
    Timer {
        id: tick
        running: /* } */ (true)
        repeat:
            true
        onTriggered: { if (busy) { other.stop() } }
    }
    Timer { running: true; repeat: true; onTriggered: stop() }
    Timer { id: retry; running:true; repeat:true; onTriggered: { if (ok) retry.stop() } }
    Timer { running: true
        && player.playing
        repeat: true
    }
    Timer { repeat: true; running: true; onTriggered: console.log('stop()') }
    Timer { running: false; repeat: true }
    Loader { sourceComponent: Component { Process {} } }
    Image { sourceSize.width: 32; sourceSize.height: 32 }
    Image { sourceSize: Qt.size(10, 10) }
    Image { /* sourceSize.width: 1 */ Image { sourceSize.width: 4 } }
""", "inline.qml")
assert len(row["timers"]) == 8, row
assert row["loaders"] == row["processes"] == row["unbounded_images"] == 1, row
assert ungated([row]) == [
    f"inline.qml:{line} timer runs unconditionally" for line in (5, 6, 19)
], row["timers"]
assert module["unbounded_images"]([row]) == [
    "inline.qml has 1 unbounded image declaration(s) (no sourceSize)"
], row
print("QML inventory handles inline timers, nested objects, comments and per-image bounds.")
