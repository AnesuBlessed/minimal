import QtQuick
import "../core"
import "../services"

// The ring around a round media cover: 48 rounded bars that move with the
// music (services/AudioSpectrum.qml), mirrored left and right with the low
// notes at the bottom, in the cover's own colour. Paused, they settle into
// a quiet dotted ring.
//
// Place it over the cover's frame (same centre); the cover itself is
// `coverSize` across and the bars use the band between it and the edge.
Item {
    id: root

    property real coverSize: Math.min(width, height) * 0.7
    property color accent: Theme.surfaceText
    // Bars move only while this is true and the ring is visible.
    property bool active: true
    readonly property bool live: visible && active && MediaService.playing

    readonly property int count: 48
    readonly property real centre: Math.min(width, height) / 2
    readonly property real inner: coverSize / 2 + Math.max(4, centre * 0.06)
    readonly property real band: Math.max(6, centre - inner)
    readonly property real barWidth: Math.max(2, Math.min(4, centre * 0.035))

    implicitWidth: coverSize * 1.42
    implicitHeight: implicitWidth

    // Ask for levels only while bars can show them.
    property bool holding: false
    function updateHold(): void {
        const want = live
        if (want === holding)
            return
        holding = want
        if (want)
            AudioSpectrum.acquire()
        else
            AudioSpectrum.release()
    }
    onLiveChanged: updateHold()
    Component.onCompleted: updateHold()
    Component.onDestruction: if (holding) {
        holding = false
        AudioSpectrum.release()
    }

    // Mirror: index 0 sits at the top, `count / 2` at the bottom; the band
    // number grows towards the bottom on both sides, so the bass is grounded.
    function levelAt(index: int): real {
        const half = count / 2
        const fromTop = index <= half ? index : count - index
        const bandIndex = Math.round((half - fromTop) / half * (AudioSpectrum.bands - 1))
        const value = AudioSpectrum.levels[bandIndex]
        return value === undefined ? 0 : value
    }

    Repeater {
        // A dashboard with no player needs no bar or rotation objects.
        model: MediaService.available ? root.count : 0

        Rectangle {
            id: bar
            required property int index
            readonly property real level: root.live ? root.levelAt(index) : 0
            readonly property real length: root.live
                ? root.barWidth + level * (root.band - root.barWidth)
                : root.barWidth
            x: root.width / 2 - width / 2
            y: root.height / 2 - root.inner - height
            width: root.barWidth
            height: length
            radius: width / 2
            antialiasing: true
            color: Qt.alpha(root.accent, root.live ? 0.42 + 0.5 * level : 0.28)
            transform: Rotation {
                origin.x: bar.width / 2
                origin.y: bar.height + root.inner
                angle: bar.index * 360 / root.count
            }
            // Levels arrive smoothed from AudioSpectrum, and this behavior
            // retargets every tick, so bars glide between the 20 Hz samples
            // — and settle into the dotted ring (and wake from it) with the
            // same curve instead of snapping.
            Behavior on height {
                enabled: root.visible
                NumberAnimation { duration: Animations.normal; easing.type: Easing.OutCubic }
            }
        }
    }
}
