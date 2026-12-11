pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

// Live levels of the music, for the ring of bars around the media cover
// (components/MediaRing.qml). One source for every ring on screen.
//
// It costs nothing unless it is looked at: cava runs only while music plays
// AND a ring is visible (rings call acquire()/release()), and stops the
// moment either ends. Without cava, or when cava cannot read the sound, the
// rings get a gentle generated motion instead; with Reduced motion on they
// stay still.
//
// `levels` holds `bands` values from 0 to 1, lowest frequencies first.
Singleton {
    id: root

    readonly property int bands: 24
    property var levels: zeros()
    // "cava" | "motion" | "" (still)
    readonly property string source: !wanted ? "" : cavaUsable ? "cava" : "motion"

    property int users: 0
    readonly property bool wanted: users > 0 && MediaService.playing
        && !Config.appearance.reducedMotion
    // Turns false when cava is missing or keeps failing; motion takes over
    // until the shell restarts.
    property bool cavaUsable: true
    property int cavaFailures: 0

    function acquire(): void { users += 1 }
    function release(): void { users = Math.max(0, users - 1) }

    function zeros(): var {
        const out = []
        for (let i = 0; i < bands; i++)
            out.push(0)
        return out
    }

    onWantedChanged: {
        if (!wanted)
            levels = zeros()
    }

    Process {
        id: cava
        running: root.wanted && root.cavaUsable
        command: [Quickshell.shellDir + "/scripts/cava-feed.sh", String(root.bands)]
        stdout: SplitParser {
            onRead: line => {
                const parts = line.split(";")
                const next = []
                for (let i = 0; i < root.bands; i++) {
                    const value = Number(parts[i])
                    next.push(Number.isFinite(value) ? Math.min(1, Math.max(0, value / 100)) : 0)
                }
                root.levels = next
            }
        }
        onExited: code => {
            // Stopped on purpose (music paused, ring hidden): not a failure.
            if (!root.wanted)
                return
            root.cavaFailures += 1
            // 127: no cava at all. Otherwise try twice before giving up.
            if (code === 127 || root.cavaFailures >= 2) {
                root.cavaUsable = false
                console.info("Minimal: music levels use a generated motion (cava "
                    + (code === 127 ? "is not installed" : "could not read the sound") + ")")
            } else {
                cavaRetry.restart()
            }
        }
    }
    Timer {
        id: cavaRetry
        interval: 2000
        onTriggered: if (root.wanted && root.cavaUsable) cava.running = true
    }

    // The fallback: slow, overlapping waves, lively in the low bands.
    property real phase: 0
    Timer {
        running: root.wanted && !root.cavaUsable
        interval: 50
        repeat: true
        onTriggered: {
            root.phase += 0.05
            const next = []
            for (let i = 0; i < root.bands; i++) {
                const low = 1 - i / root.bands
                const wave = 0.5 + 0.5 * Math.sin(root.phase * 2.3 + i * 0.55)
                    * Math.sin(root.phase * 1.1 + i * 1.7)
                next.push(Math.max(0, Math.min(1, (0.18 + 0.5 * low) * wave + 0.08)))
            }
            root.levels = next
        }
    }
}
