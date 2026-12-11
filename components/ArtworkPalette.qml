import QtQuick
import "../core"

// Colours taken from the cover art (or video thumbnail) that is playing, so
// the media views wear the look of the media itself:
//   accent  the cover's most vivid colour, lifted (or deepened in the light
//           theme) until it reads on the backdrop: progress, play button
//   base    the cover's overall colour, darkened (or lightened) into a
//           backdrop the theme's text stays readable on
//   aspect  the artwork's width / height; above ~1.3 it is a video frame
// The image is loaded into a 32 x 32 canvas, read back once per artwork on
// the GUI thread (about a thousand pixels) and unloaded again. Nothing runs
// while the artwork stays the same. Without artwork the theme colours stay;
// a grey cover (a misty video, a black-and-white photo) gets a quiet grey.
Item {
    id: root

    property url source: ""
    property color fallbackAccent: Theme.primary
    property color fallbackBase: Theme.surfaceContainer

    readonly property bool ready: hasColours && source.toString().length > 0
    readonly property bool video: ready && aspect > 1.3
    readonly property color accent: ready ? accentValue : fallbackAccent
    readonly property color base: ready ? baseValue : fallbackBase
    property real aspect: 1

    property bool hasColours: false
    property color accentValue: fallbackAccent
    property color baseValue: fallbackBase

    // Hidden but rendered: a Canvas only paints while it is part of the
    // scene. One pixel of size keeps it out of the way.
    width: 1
    height: 1
    opacity: 0
    enabled: false

    property string loadedSource: ""

    onSourceChanged: sample()
    Component.onCompleted: sample()

    function sample(): void {
        const next = source.toString()
        loadedSource = next
        if (next.length === 0) {
            hasColours = false
            return
        }
        if (sampler.isImageLoaded(next))
            sampler.requestPaint()
        else
            sampler.loadImage(next)
    }

    // Pure function of the sampled pixels, so it can be tested on its own.
    // `pixels` is RGBA bytes; returns { accent, base, vivid } where accent
    // and base are [r, g, b] in 0..1 and vivid is false for a grey image.
    function analyse(pixels: var): var {
        const bins = 24
        const weight = new Array(bins).fill(0)
        const sums = []
        for (let b = 0; b < bins; b++) sums.push([0, 0, 0])
        let avg = [0, 0, 0]
        let count = 0
        let vividTotal = 0
        for (let i = 0; i + 3 < pixels.length; i += 4) {
            if (pixels[i + 3] < 128)
                continue
            const r = pixels[i] / 255, g = pixels[i + 1] / 255, bl = pixels[i + 2] / 255
            avg[0] += r; avg[1] += g; avg[2] += bl
            count++
            const max = Math.max(r, g, bl), min = Math.min(r, g, bl)
            const chroma = max - min
            const sat = max > 0 ? chroma / max : 0
            if (sat < 0.22 || max < 0.22 || chroma < 0.08)
                continue
            let hue
            if (max === r) hue = ((g - bl) / chroma + 6) % 6
            else if (max === g) hue = (bl - r) / chroma + 2
            else hue = (r - g) / chroma + 4
            const bin = Math.min(bins - 1, Math.floor(hue / 6 * bins))
            // Vivid, bright pixels count most; a small sliver of a strong
            // colour still beats a large dull area.
            const w = sat * sat * max
            weight[bin] += w
            sums[bin][0] += r * w; sums[bin][1] += g * w; sums[bin][2] += bl * w
            vividTotal += w
        }
        if (count === 0)
            return null
        avg = avg.map(v => v / count)
        // The strongest hue, together with its two neighbours.
        let best = 0, bestScore = -1
        for (let b = 0; b < bins; b++) {
            const score = weight[(b + bins - 1) % bins] * 0.5 + weight[b] + weight[(b + 1) % bins] * 0.5
            if (score > bestScore) { bestScore = score; best = b }
        }
        let accent = avg
        const vivid = vividTotal / count > 0.02
        if (vivid) {
            let w = 0, acc = [0, 0, 0]
            for (const b of [(best + bins - 1) % bins, best, (best + 1) % bins]) {
                w += weight[b]
                acc[0] += sums[b][0]; acc[1] += sums[b][1]; acc[2] += sums[b][2]
            }
            accent = acc.map(v => v / Math.max(1e-6, w))
        }
        return { accent: accent, base: avg, vivid: vivid }
    }

    function finish(result: var): void {
        if (!result) {
            hasColours = false
            return
        }
        const dark = Theme.dark
        const a = Qt.rgba(result.accent[0], result.accent[1], result.accent[2], 1)
        const b = Qt.rgba(result.base[0], result.base[1], result.base[2], 1)
        // Readable on the backdrop: light and lively on dark, deep on light.
        const accentSat = result.vivid ? Math.max(0.5, Math.min(0.9, a.hslSaturation)) : 0.08
        accentValue = Qt.hsla(a.hslHue < 0 ? 0 : a.hslHue, accentSat,
            dark ? Math.max(0.66, Math.min(0.78, a.hslLightness)) : Math.min(0.40, Math.max(0.30, a.hslLightness)), 1)
        const baseHue = b.hslHue < 0 ? (a.hslHue < 0 ? 0 : a.hslHue) : b.hslHue
        baseValue = Qt.hsla(baseHue, Math.min(0.5, b.hslSaturation),
            dark ? Math.max(0.10, Math.min(0.17, b.hslLightness * 0.45)) : Math.max(0.86, Math.min(0.92, 0.80 + b.hslLightness * 0.15)), 1)
        hasColours = true
    }

    // The colours are fitted to the theme, so a light/dark switch resamples.
    Connections {
        target: Theme
        function onDarkChanged(): void { root.sample() }
    }

    Image {
        id: probe
        // Width only: the height follows the artwork, which gives the aspect.
        source: root.source
        sourceSize.width: 48
        asynchronous: true
        cache: false
        visible: false
        onStatusChanged: {
            if (status === Image.Ready)
                root.aspect = implicitHeight > 0 ? implicitWidth / implicitHeight : 1
        }
    }

    Canvas {
        id: sampler
        width: 32
        height: 32
        renderTarget: Canvas.Image
        renderStrategy: Canvas.Immediate
        // A paint asked for before the canvas has its context (the image
        // was quicker than the first frame) is dropped; ask again.
        onAvailableChanged: {
            if (available)
                requestPaint()
        }
        onImageLoaded: requestPaint()
        onPaint: {
            const url = root.loadedSource
            if (!available || url.length === 0 || !isImageLoaded(url))
                return
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            ctx.drawImage(url, 0, 0, width, height)
            root.finish(root.analyse(ctx.getImageData(0, 0, width, height).data))
            // The colours are kept; the decoded image is not needed any more.
            unloadImage(url)
        }
    }
}
