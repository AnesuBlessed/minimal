import QtQuick
import "../core"

// The next hours as one temperature line: a soft curve through each hour's
// reading with the figure above it, the hour and its icon on top and the
// chance of rain underneath when there is one. "Now" sits in a faint column.
// The curve is drawn on a Canvas, so it renders on every scene-graph backend.
Item {
    id: root

    property var hours: []

    readonly property int count: hours.length
    readonly property real columnWidth: count > 0 ? width / count : width
    readonly property real lowest: count > 0
        ? Math.min.apply(null, hours.map(hour => hour.temperature)) : 0
    readonly property real highest: count > 0
        ? Math.max.apply(null, hours.map(hour => hour.temperature)) : 1
    readonly property bool anyRain: hours.some(hour => hour.precipitation > 0)

    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    // Rows, top to bottom.
    readonly property real timeHeight: px(Theme.textCaption) + 4
    readonly property real iconSize: Config.island.expandedPixelSize(16, true)
    readonly property real iconTop: timeHeight + 4
    readonly property real labelHeight: px(Theme.textSmall) + 4
    readonly property real curveTop: iconTop + iconSize + 8 + labelHeight
    readonly property real curveHeight: 24
    readonly property real rainTop: curveTop + curveHeight + 8
    readonly property real rainHeight: anyRain ? px(Theme.textCaption) + 2 : 0

    implicitHeight: Math.ceil(rainTop + rainHeight)

    function pointX(index: int): real {
        return columnWidth * (index + 0.5)
    }
    function pointY(temperature: real): real {
        const span = Math.max(1, highest - lowest)
        return curveTop + curveHeight * (1 - (temperature - lowest) / span)
    }

    onHoursChanged: curve.requestPaint()
    onWidthChanged: curve.requestPaint()
    onHeightChanged: curve.requestPaint()

    Rectangle {
        visible: root.count > 0
        x: 2
        y: -6
        width: root.columnWidth - 4
        height: root.height + 12
        radius: Theme.radiusMedium
        color: Theme.fillSubtle
    }

    Canvas {
        id: curve
        anchors.fill: parent
        antialiasing: true

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            if (root.count < 2)
                return

            const points = root.hours.map((hour, index) => ({
                x: root.pointX(index), y: root.pointY(hour.temperature)
            }))
            // Catmull-Rom through every reading, so the line meets each dot.
            function trace() {
                ctx.moveTo(points[0].x, points[0].y)
                for (let i = 0; i < points.length - 1; i++) {
                    const p0 = points[Math.max(0, i - 1)]
                    const p1 = points[i]
                    const p2 = points[i + 1]
                    const p3 = points[Math.min(points.length - 1, i + 2)]
                    ctx.bezierCurveTo(p1.x + (p2.x - p0.x) / 6, p1.y + (p2.y - p0.y) / 6,
                        p2.x - (p3.x - p1.x) / 6, p2.y - (p3.y - p1.y) / 6, p2.x, p2.y)
                }
            }

            const floor = root.curveTop + root.curveHeight + 6
            const fill = ctx.createLinearGradient(0, root.curveTop, 0, floor)
            fill.addColorStop(0, Qt.alpha(Theme.surfaceText, 0.12))
            fill.addColorStop(1, Qt.alpha(Theme.surfaceText, 0))
            ctx.beginPath()
            trace()
            ctx.lineTo(points[points.length - 1].x, floor)
            ctx.lineTo(points[0].x, floor)
            ctx.closePath()
            ctx.fillStyle = fill
            ctx.fill()

            ctx.beginPath()
            trace()
            ctx.lineWidth = 1.5
            ctx.lineJoin = "round"
            ctx.lineCap = "round"
            ctx.strokeStyle = Qt.alpha(Theme.surfaceText, 0.55)
            ctx.stroke()

            for (let i = 1; i < points.length; i++) {
                ctx.beginPath()
                ctx.arc(points[i].x, points[i].y, 2, 0, Math.PI * 2)
                ctx.fillStyle = Qt.alpha(Theme.surfaceText, 0.55)
                ctx.fill()
            }
            // Now: a solid dot in a soft halo.
            ctx.beginPath()
            ctx.arc(points[0].x, points[0].y, 7, 0, Math.PI * 2)
            ctx.fillStyle = Qt.alpha(Theme.surfaceText, 0.14)
            ctx.fill()
            ctx.beginPath()
            ctx.arc(points[0].x, points[0].y, 3.5, 0, Math.PI * 2)
            ctx.fillStyle = Theme.surfaceText
            ctx.fill()
        }

        Connections {
            target: Theme
            function onSurfaceTextChanged() { curve.requestPaint() }
        }
    }

    Repeater {
        model: root.hours
        delegate: Item {
            id: hourColumn
            required property var modelData
            required property int index
            readonly property bool current: index === 0
            x: root.columnWidth * index
            width: root.columnWidth
            height: root.height

            Text {
                width: parent.width
                height: root.timeHeight
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: hourColumn.modelData.time
                color: hourColumn.current ? Theme.surfaceText : Theme.surfaceVariantText
                font.family: hourColumn.current ? Typefaces.headingSemiBold
                    : Config.appearance.fontFamily
                font.weight: hourColumn.current ? Font.DemiBold : Font.Normal
                font.capitalization: hourColumn.current ? Font.AllUppercase : Font.MixedCase
                font.letterSpacing: hourColumn.current ? root.px(Theme.textCaption - 1) * 0.12 : 0
                font.pixelSize: root.px(hourColumn.current ? Theme.textCaption - 1 : Theme.textCaption)
                font.features: { "tnum": 1 }
            }
            Text {
                y: root.iconTop
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: hourColumn.modelData.icon
                color: Theme.surfaceText
                font.family: Icons.family
                font.pixelSize: root.iconSize
            }
            Text {
                y: root.pointY(hourColumn.modelData.temperature) - root.labelHeight - 3
                width: parent.width
                height: root.labelHeight
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignBottom
                text: hourColumn.modelData.temperature + "°"
                color: Theme.surfaceText
                font.family: Typefaces.softMedium
                font.weight: Font.Medium
                font.pixelSize: root.px(hourColumn.current ? Theme.textBody : Theme.textSmall + 1)
            }
            Row {
                y: root.rainTop
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 2
                visible: hourColumn.modelData.precipitation > 0
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Icons.droplets
                    color: Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(9, true)
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: hourColumn.modelData.precipitation + "%"
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textCaption - 1)
                    font.features: { "tnum": 1 }
                }
            }
        }
    }
}
