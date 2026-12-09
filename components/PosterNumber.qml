import QtQuick
import "../core"

// The poster day number shared by the Calendar card and the Dashboard date
// card, matching the lock screen's (tools/render-lock-date-masks.py): Bebas
// Neue in one colour, optionally stretched taller, solid at the top and
// fading out towards the bottom. The item's box is exactly the digits' ink height
// (times the stretch), so callers can place it without font metrics.
// Drawn on a Canvas: a gradient text fill needs no shader effect, so it
// renders the same on every scene-graph backend.
Item {
    id: root

    property string text: ""
    property real pixelSize: 100
    property color color: Theme.primary
    // Vertical stretch of the figures; the lock screen uses 1.5.
    property real stretch: 1
    // The fade holds full strength down to fadeFrom and reaches zero at
    // fadeTo, both as fractions of the digits' height.
    property real fadeFrom: 0.38
    property real fadeTo: 0.96
    // Opacity the figures fade down to; 0 fades them out completely.
    property real fadeOpacity: 0
    property real letterSpacing: pixelSize * 0.01

    // Bebas Neue's figures are 0.7 of the font size tall; round ones
    // overshoot that a little, so the canvas keeps some headroom.
    readonly property real digitHeight: pixelSize * 0.7
    readonly property real overshoot: Math.ceil(pixelSize * 0.04)

    implicitWidth: Math.ceil(metrics.advanceWidth
        + Math.max(0, root.text.length - 1) * root.letterSpacing)
    implicitHeight: Math.round(digitHeight * stretch)
    Accessible.ignored: true

    TextMetrics {
        id: metrics
        text: root.text
        font.family: Typefaces.numeral
        font.pixelSize: root.pixelSize
    }

    onTextChanged: canvas.requestPaint()
    onPixelSizeChanged: canvas.requestPaint()
    onColorChanged: canvas.requestPaint()
    onStretchChanged: canvas.requestPaint()
    onFadeFromChanged: canvas.requestPaint()
    onFadeToChanged: canvas.requestPaint()
    onFadeOpacityChanged: canvas.requestPaint()

    Connections {
        target: Typefaces
        function onNumeralChanged() { canvas.requestPaint() }
    }

    Canvas {
        id: canvas
        x: -root.overshoot
        y: -root.overshoot * root.stretch
        width: root.width + root.overshoot * 2
        height: root.height + root.overshoot * root.stretch * 2
        antialiasing: true
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            if (!root.text.length || root.digitHeight <= 0)
                return

            // Draw in unstretched units, then stretch the whole drawing.
            ctx.scale(1, root.stretch)
            ctx.translate(root.overshoot, root.overshoot)
            const gradient = ctx.createLinearGradient(0, 0, 0, root.digitHeight)
            gradient.addColorStop(0, root.color)
            gradient.addColorStop(Math.max(0, Math.min(1, root.fadeFrom)), root.color)
            const faded = Qt.alpha(root.color, root.color.a * root.fadeOpacity)
            gradient.addColorStop(Math.max(0, Math.min(1, root.fadeTo)), faded)
            gradient.addColorStop(1, faded)
            ctx.fillStyle = gradient
            ctx.font = root.pixelSize + "px \"" + Typefaces.numeral + "\""
            ctx.textBaseline = "alphabetic"

            // One glyph at a time so the tracking matches the lock screen.
            let x = 0
            for (const glyph of root.text) {
                ctx.fillText(glyph, x, root.digitHeight)
                x += ctx.measureText(glyph).width + root.letterSpacing
            }
        }
    }
}
