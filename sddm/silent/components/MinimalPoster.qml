import QtQuick

// The lock screen's date poster, rebuilt for the greeter: a quiet greeting,
// today's number in tall Bebas Neue in the wallpaper accent fading into the
// background, the weekday stacked down its first digit, the month in wide
// Montserrat capitals over it, then the time, a hairline and the weather in
// Jost when the shell left a recent reading behind.
//
//      Good evening
//    █S██ ███
//    █A █ █   DECEMBER
//    █T █ ███ 20:41
//    █U █   █ ────
//    █R██ ███ ☁ 24°
//     D       Partly cloudy
//     A       High 26° · Low 14°
//     Y
Item {
    id: poster

    property real u: 1
    property date now: new Date()

    readonly property string day: Qt.formatDate(now, "dd")
    readonly property real numberSize: 400 * u
    readonly property real stretch: 1.22
    readonly property real digitHeight: numberSize * 0.7
    readonly property real overshoot: Math.ceil(numberSize * 0.04)
    readonly property real tracking: numberSize * 0.012

    implicitWidth: textColumn.x + textColumn.width
    implicitHeight: greetingText.height + 22 * u + digitHeight * stretch

    Accessible.role: Accessible.StaticText
    Accessible.name: Qt.formatDate(now, "dddd d MMMM") + ", " + Qt.formatTime(now, "HH:mm")
        + (Minimal.weatherFresh ? ", " + Minimal.weatherTemperature + " " + Minimal.weatherCondition : "")

    TextMetrics {
        id: dayMetrics
        text: poster.day
        font.family: Minimal.numeral
        font.pixelSize: poster.numberSize
    }
    TextMetrics {
        id: firstDigit
        text: poster.day.charAt(0)
        font.family: Minimal.numeral
        font.pixelSize: poster.numberSize
    }

    Text {
        id: greetingText
        x: 4 * u
        text: Minimal.greeting(poster.now)
        color: Minimal.text
        font.family: Minimal.soft
        font.pixelSize: 24 * u
    }

    // The day number, drawn on a Canvas so the fill can fade like hyprlock's.
    Canvas {
        id: dayCanvas
        x: -poster.overshoot
        y: greetingText.height + 22 * poster.u - poster.overshoot * poster.stretch
        width: dayMetrics.advanceWidth + poster.tracking + poster.overshoot * 2
        height: (poster.digitHeight + poster.overshoot * 2) * poster.stretch
        antialiasing: true

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            ctx.scale(1, poster.stretch)
            ctx.translate(poster.overshoot, poster.overshoot)
            const tint = Minimal.accent
            const gradient = ctx.createLinearGradient(0, 0, 0, poster.digitHeight)
            gradient.addColorStop(0, Qt.rgba(tint.r, tint.g, tint.b, 0.78))
            gradient.addColorStop(0.32, Qt.rgba(tint.r, tint.g, tint.b, 0.72))
            gradient.addColorStop(1, Qt.rgba(tint.r, tint.g, tint.b, 0))
            ctx.fillStyle = gradient
            ctx.font = poster.numberSize + "px \"" + Minimal.numeral + "\""
            ctx.textBaseline = "alphabetic"
            let x = 0
            for (const glyph of poster.day) {
                ctx.fillText(glyph, x, poster.digitHeight)
                x += ctx.measureText(glyph).width + poster.tracking
            }
        }

        Connections {
            target: poster
            function onDayChanged() { dayCanvas.requestPaint() }
            function onNumberSizeChanged() { dayCanvas.requestPaint() }
        }
        Connections {
            target: Minimal
            function onAccentChanged() { dayCanvas.requestPaint() }
            function onNumeralChanged() { dayCanvas.requestPaint() }
        }
    }

    // Weekday, one letter per line, down the middle of the first digit.
    Column {
        id: weekday
        readonly property string name: Qt.formatDate(poster.now, "dddd").toUpperCase()
        x: firstDigit.advanceWidth / 2 - width / 2
        y: dayCanvas.y + poster.overshoot * poster.stretch
            + (poster.digitHeight * poster.stretch - height) * 0.42
        spacing: 2 * poster.u
        Repeater {
            model: weekday.name.split("")
            delegate: Text {
                required property string modelData
                anchors.horizontalCenter: parent.horizontalCenter
                text: modelData
                color: Minimal.text
                font.family: Minimal.heading
                font.weight: Font.Bold
                font.pixelSize: 15 * poster.u
            }
        }
    }

    Column {
        id: textColumn
        x: dayMetrics.advanceWidth * 0.52
        y: dayCanvas.y + poster.overshoot * poster.stretch + poster.digitHeight * poster.stretch * 0.2
        spacing: 0

        Text {
            text: Qt.formatDate(poster.now, "MMMM").toUpperCase()
            color: Minimal.text
            font.family: Minimal.heading
            font.weight: Font.Bold
            font.pixelSize: 84 * poster.u
            font.letterSpacing: 1 * poster.u
        }
        Text {
            topPadding: 2 * poster.u
            leftPadding: 6 * poster.u
            text: Qt.formatTime(poster.now, "HH:mm")
            color: Minimal.text
            font.family: Minimal.headingSemiBold
            font.weight: Font.DemiBold
            font.pixelSize: 28 * poster.u
            font.letterSpacing: 3 * poster.u
        }
        Item {
            width: 1
            height: 18 * poster.u
        }
        Rectangle {
            x: 8 * poster.u
            width: 110 * poster.u
            height: Math.max(1, 2 * poster.u)
            radius: height / 2
            color: Qt.rgba(1, 1, 1, 0.55)
        }
        Item {
            width: 1
            height: 22 * poster.u
        }
        Row {
            visible: Minimal.weatherFresh
            leftPadding: 6 * poster.u
            spacing: 12 * poster.u
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: Minimal.iconsReady && Minimal.weatherIcon.length > 0
                text: Minimal.weatherIcon
                color: Minimal.text
                font.family: Minimal.icons
                font.pixelSize: 34 * poster.u
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Minimal.weatherTemperature
                color: Minimal.text
                font.family: Minimal.heading
                font.weight: Font.Bold
                font.pixelSize: 38 * poster.u
            }
        }
        Text {
            visible: Minimal.weatherFresh && text.length > 0
            topPadding: 8 * poster.u
            leftPadding: 8 * poster.u
            text: Minimal.weatherCondition
            color: Minimal.text
            font.family: Minimal.soft
            font.pixelSize: 22 * poster.u
        }
        Text {
            visible: Minimal.weatherFresh && text.length > 0
            topPadding: 4 * poster.u
            leftPadding: 8 * poster.u
            text: Minimal.weatherDetail
            color: Minimal.muted
            font.family: Minimal.soft
            font.pixelSize: 17 * poster.u
        }
    }
}
