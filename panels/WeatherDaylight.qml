import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"

// Today's daylight as the sun's path: sunrise on the left, sunset on the
// right and an arc between them with the sun where it is now. Under the
// horizon, a soft line says how much daylight is left (or when the sun
// rises again). Drawn on a Canvas so it renders on every backend.
Item {
    id: root

    property string sunrise: ""
    property string sunset: ""
    property date now: new Date()

    function minutesOf(clock: string): real {
        const match = /^(\d{1,2}):(\d{2})$/.exec(clock || "")
        return match ? Number(match[1]) * 60 + Number(match[2]) : NaN
    }
    function durationLabel(minutes: real): string {
        const total = Math.max(0, Math.round(minutes))
        const hours = Math.floor(total / 60)
        const rest = total % 60
        return hours > 0 ? hours + "h " + rest + "m" : rest + "m"
    }
    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    readonly property real riseMinutes: minutesOf(sunrise)
    readonly property real setMinutes: minutesOf(sunset)
    readonly property bool known: Number.isFinite(riseMinutes)
        && Number.isFinite(setMinutes) && setMinutes > riseMinutes
    readonly property real nowMinutes: now.getHours() * 60 + now.getMinutes()
    readonly property bool sunUp: known && nowMinutes >= riseMinutes && nowMinutes <= setMinutes
    readonly property real progress: known
        ? Math.max(0, Math.min(1, (nowMinutes - riseMinutes) / (setMinutes - riseMinutes))) : 0
    readonly property string caption: !known ? "Sun times unavailable"
        : sunUp ? durationLabel(setMinutes - nowMinutes) + " of daylight left"
        : nowMinutes < riseMinutes ? "Sun rises in " + durationLabel(riseMinutes - nowMinutes)
        : durationLabel(setMinutes - riseMinutes) + " of daylight today"

    implicitHeight: 92
    Accessible.role: Accessible.StaticText
    Accessible.name: "Sunrise " + sunrise + ", sunset " + sunset + ". " + caption

    onProgressChanged: arc.requestPaint()
    onSunUpChanged: arc.requestPaint()

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space4

        ColumnLayout {
            Layout.alignment: Qt.AlignBottom
            spacing: 0
            Kicker { text: "Sunrise" }
            Text {
                text: root.sunrise
                color: Theme.surfaceText
                font.family: Typefaces.numeral
                font.pixelSize: root.px(30)
                font.letterSpacing: 0.5
            }
        }

        Item {
            id: sky
            Layout.fillWidth: true
            Layout.fillHeight: true

            readonly property real horizon: height - captionText.height - 8

            Canvas {
                id: arc
                anchors.fill: parent
                antialiasing: true
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    ctx.clearRect(0, 0, width, height)
                    const base = sky.horizon
                    const rx = Math.max(10, width / 2 - 10)
                    const ry = Math.max(10, base - 10)
                    const cx = width / 2

                    // Horizon
                    ctx.beginPath()
                    ctx.moveTo(0, base + 0.5)
                    ctx.lineTo(width, base + 0.5)
                    ctx.lineWidth = 1
                    ctx.strokeStyle = Theme.hairline
                    ctx.stroke()

                    function pathTo(fraction) {
                        const steps = Math.max(2, Math.round(48 * fraction))
                        ctx.beginPath()
                        for (let i = 0; i <= steps; i++) {
                            const angle = Math.PI * fraction * i / steps
                            const x = cx - rx * Math.cos(angle)
                            const y = base - ry * Math.sin(angle)
                            if (i === 0)
                                ctx.moveTo(x, y)
                            else
                                ctx.lineTo(x, y)
                        }
                    }
                    // The whole day, dashed, then the part already lit.
                    ctx.setLineDash([2, 4])
                    pathTo(1)
                    ctx.lineWidth = 1.5
                    ctx.strokeStyle = Qt.alpha(Theme.surfaceVariantText, 0.45)
                    ctx.stroke()
                    ctx.setLineDash([])
                    if (!root.known)
                        return

                    const lit = root.sunUp ? root.progress : (root.progress >= 1 ? 1 : 0)
                    if (lit > 0) {
                        pathTo(lit)
                        ctx.lineWidth = 2
                        ctx.lineCap = "round"
                        ctx.strokeStyle = Qt.alpha(Theme.surfaceText, 0.8)
                        ctx.stroke()
                    }
                    if (!root.sunUp)
                        return
                    const angle = Math.PI * root.progress
                    const sx = cx - rx * Math.cos(angle)
                    const sy = base - ry * Math.sin(angle)
                    ctx.beginPath()
                    ctx.arc(sx, sy, 10, 0, Math.PI * 2)
                    ctx.fillStyle = Qt.alpha(Theme.surfaceText, 0.12)
                    ctx.fill()
                    ctx.beginPath()
                    ctx.arc(sx, sy, 5, 0, Math.PI * 2)
                    ctx.fillStyle = Theme.surfaceText
                    ctx.fill()
                }

                Connections {
                    target: Theme
                    function onSurfaceTextChanged() { arc.requestPaint() }
                }
            }

            Text {
                id: captionText
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                text: root.caption
                color: Theme.surfaceVariantText
                font.family: Typefaces.soft
                font.pixelSize: root.px(Theme.textSmall + 1)
            }
        }

        ColumnLayout {
            Layout.alignment: Qt.AlignBottom
            spacing: 0
            Kicker {
                Layout.alignment: Qt.AlignRight
                text: "Sunset"
            }
            Text {
                Layout.alignment: Qt.AlignRight
                text: root.sunset
                color: Theme.surfaceText
                font.family: Typefaces.numeral
                font.pixelSize: root.px(30)
                font.letterSpacing: 0.5
            }
        }
    }
}
