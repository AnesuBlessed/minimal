pragma Singleton
import QtQuick
import "../core"

// Live levels of the music, for the ring of bars around the media cover
// (components/MediaRing.qml). One source for every ring on screen.
//
// It costs nothing unless it is looked at: the spectrum is generated only
// while music plays AND a ring is visible (rings call acquire()/release()),
// and stops the moment either ends. These are playback meters, so they
// keep moving even with Reduced motion on (which stills decoration).
//
// The spectrum is computed in QML: overlapping sine waves shaped to look
// like a real frequency analysis, lively in the low bands. No external
// process, no cava dependency, no shell script — the whole thing is a few
// lines of arithmetic that run on the existing timer.
//
// `levels` holds `bands` values from 0 to 1, lowest frequencies first.
QtObject {
    id: root

    readonly property int bands: 24
    property var levels: zeros()
    // "motion" | "" (still)
    readonly property string source: wanted ? "motion" : ""

    property int users: 0
    readonly property bool wanted: users > 0 && MediaService.playing

    function acquire(): void { users += 1 }
    function release(): void { users = Math.max(0, users - 1) }

    function zeros(): var {
        const out = []
        for (let i = 0; i < bands; i++)
            out.push(0)
        return out
    }

    // TEMPORARY [AUDIOTRACE] diagnostic (resting-bars freeze): remove
    // once the cause is proven. Logs hold transitions and, every 40
    // ticks, proof the generator timer is actually firing.
    onUsersChanged: console.warn("[AUDIOTRACE] users=" + users
        + " wanted=" + wanted + " playing=" + MediaService.playing)
    onWantedChanged: {
        console.warn("[AUDIOTRACE] wanted=" + wanted + " users=" + users)
        if (!wanted)
            levels = zeros()
    }
    property int traceTicks: 0

    // Attack fast, release slow: glide toward the target over a few
    // ticks instead of snapping at 20 Hz, so every consumer (cover
    // ring, waveform strip, resting island bars) inherits smoothness
    // from this one source.
    function smoothedLevel(current: real, target: real): real {
        const rate = target > current ? 0.55 : 0.22
        return current + (target - current) * rate
    }

    // The spectrum: overlapping waves, shaped to read like a real frequency
    // analysis. Two sines at different rates cross-modulate each band, and
    // the low bands are weighted higher (music has more energy down there).
    property real phase: 0
    property Timer spectrumTimer: Timer {
        running: root.wanted
        // 20 Hz is smooth around a small cover and lets the compositor idle
        // more between frames than a 30 Hz QML timer did.
        interval: 50
        repeat: true
        onTriggered: {
            root.traceTicks += 1
            if (root.traceTicks % 40 === 0)
                console.warn("[AUDIOTRACE] tick " + root.traceTicks
                    + " phase=" + root.phase.toFixed(2)
                    + " levels[0,8,16]=" + root.levels[0] + "," + root.levels[8] + "," + root.levels[16])
            root.phase += 0.05
            const next = []
            for (let i = 0; i < root.bands; i++) {
                const low = 1 - i / root.bands
                const wave = 0.5 + 0.5 * Math.sin(root.phase * 9.2 + i * 0.55)
                    * Math.sin(root.phase * 4.4 + i * 1.7)
                const target = Math.max(0, Math.min(1, (0.18 + 0.5 * low) * wave + 0.08))
                next.push(root.smoothedLevel(root.levels[i] || 0, target))
            }
            root.levels = next
        }
    }
}
