import QtQuick
import "../core"

// Rolling history graph, Quiet style: a soft line with a faint fill below
// it over three hairline guides. The newest sample sits on the right edge
// and older ones scroll left; a short history starts part-way across rather
// than stretching. An optional second series is drawn as a line only (the
// Network graph: download filled, upload as a quieter line on top).
Item {
    id: root

    property var values: []
    property var secondValues: []
    property int capacity: 60
    // 0 scales to the largest visible sample (with a small floor so a near
    // idle link does not draw noise as full-height spikes).
    property real maxValue: 1
    property real minimumScale: 1
    property color lineColor: Theme.surfaceText
    property color secondColor: Theme.surfaceVariantText
    property color guideColor: Theme.hairline
    property real fillOpacity: 0.16
    property real lineWidth: 1.5
    property bool showHead: true
    property bool secondDashed: false

    readonly property real scaleMax: {
        if (maxValue > 0)
            return maxValue
        let peak = minimumScale
        for (const value of values || []) peak = Math.max(peak, Number(value) || 0)
        for (const value of secondValues || []) peak = Math.max(peak, Number(value) || 0)
        return peak * 1.15
    }

    implicitWidth: 160
    implicitHeight: 64

    onValuesChanged: canvas.requestPaint()
    onSecondValuesChanged: canvas.requestPaint()
    onScaleMaxChanged: canvas.requestPaint()
    onLineColorChanged: canvas.requestPaint()
    onSecondColorChanged: canvas.requestPaint()
    onGuideColorChanged: canvas.requestPaint()
    onFillOpacityChanged: canvas.requestPaint()
    onLineWidthChanged: canvas.requestPaint()
    onShowHeadChanged: canvas.requestPaint()
    onSecondDashedChanged: canvas.requestPaint()
    onCapacityChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        antialiasing: true
        renderStrategy: Canvas.Cooperative
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        function points(series: var): var {
            const list = series || []
            const count = Math.min(list.length, root.capacity)
            if (count < 1)
                return []
            const inset = Math.max(3, root.lineWidth * 1.6)
            const usable = Math.max(0, height - inset * 2)
            const step = Math.max(0, width - inset * 2) / Math.max(1, root.capacity - 1)
            const result = []
            for (let index = 0; index < count; index++) {
                const value = Number(list[list.length - count + index]) || 0
                const level = Math.max(0, Math.min(1, value / root.scaleMax))
                result.push({
                    x: width - inset - (count - 1 - index) * step,
                    y: inset + usable * (1 - level)
                })
            }
            return result
        }

        // Midpoint quadratic smoothing: passes near every sample without
        // the overshoot a cardinal spline gives on sudden spikes.
        function tracePath(ctx, pts): void {
            ctx.moveTo(pts[0].x, pts[0].y)
            for (let index = 1; index < pts.length - 1; index++) {
                const midX = (pts[index].x + pts[index + 1].x) / 2
                const midY = (pts[index].y + pts[index + 1].y) / 2
                ctx.quadraticCurveTo(pts[index].x, pts[index].y, midX, midY)
            }
            const last = pts[pts.length - 1]
            ctx.lineTo(last.x, last.y)
        }

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)

            ctx.strokeStyle = root.guideColor
            ctx.lineWidth = 1
            for (const fraction of [0.25, 0.5, 0.75]) {
                const y = Math.round(height * fraction) + 0.5
                ctx.beginPath()
                ctx.moveTo(0, y)
                ctx.lineTo(width, y)
                ctx.stroke()
            }

            const primary = points(root.values)
            if (primary.length > 1) {
                const gradient = ctx.createLinearGradient(0, 0, 0, height)
                gradient.addColorStop(0, Qt.alpha(root.lineColor, root.fillOpacity))
                gradient.addColorStop(1, Qt.alpha(root.lineColor, 0))
                ctx.beginPath()
                tracePath(ctx, primary)
                ctx.lineTo(primary[primary.length - 1].x, height)
                ctx.lineTo(primary[0].x, height)
                ctx.closePath()
                ctx.fillStyle = gradient
                ctx.fill()

                ctx.beginPath()
                tracePath(ctx, primary)
                ctx.strokeStyle = root.lineColor
                ctx.lineWidth = root.lineWidth
                ctx.lineJoin = "round"
                ctx.lineCap = "round"
                ctx.stroke()
            }

            const second = points(root.secondValues)
            if (second.length > 1) {
                ctx.beginPath()
                tracePath(ctx, second)
                if (root.secondDashed) ctx.setLineDash([4, 3])
                ctx.strokeStyle = root.secondColor
                ctx.lineWidth = root.lineWidth
                ctx.lineJoin = "round"
                ctx.lineCap = "round"
                ctx.stroke()
                if (root.secondDashed) ctx.setLineDash([])
            }

            // A lone current reading is useful during the first sampling
            // window: show it as a point, not as a trend or a loading label.
            if (primary.length === 1) {
                const current = primary[0]
                const radius = Math.max(2, root.lineWidth * 1.5)
                const x = Math.max(radius, Math.min(width - radius, current.x))
                const y = Math.max(radius, Math.min(height - radius, current.y))
                ctx.beginPath()
                ctx.arc(x, y, radius, 0, Math.PI * 2)
                ctx.fillStyle = root.lineColor
                ctx.fill()
            } else if (root.showHead && primary.length > 1) {
                const head = primary[primary.length - 1]
                const radius = root.lineWidth * 1.6
                const x = Math.max(radius, Math.min(width - radius, head.x))
                const y = Math.max(radius, Math.min(height - radius, head.y))
                ctx.beginPath()
                ctx.arc(x, y, radius, 0, Math.PI * 2)
                ctx.fillStyle = root.lineColor
                ctx.fill()
            }
            if (second.length === 1) {
                const current = second[0]
                const radius = Math.max(2, root.lineWidth * 1.5)
                const x = Math.max(radius, Math.min(width - radius, current.x))
                const y = Math.max(radius, Math.min(height - radius, current.y))
                ctx.beginPath()
                ctx.arc(x, y, radius, 0, Math.PI * 2)
                ctx.fillStyle = root.secondColor
                ctx.fill()
            }
        }
    }
}
