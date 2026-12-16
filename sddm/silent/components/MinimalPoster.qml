import QtQuick

// Match hyprlock.conf. Offsets are relative to the vertical centre of
// the screen, with the number starting 64 logical pixels from the left.
Item {
    id: poster

    property real u: 1
    property date now: new Date()

    readonly property string day: Qt.formatDate(now, "dd")
    readonly property real numberSize: Math.round(640 * 267 / 489 * u)
    readonly property real stretch: 1.5
    readonly property real digitHeight: numberSize * 0.7
    readonly property real overshoot: Math.ceil(numberSize * 0.04)
    readonly property real tracking: numberSize * 6 / 640

    implicitWidth: textColumn.x + textColumn.width
    implicitHeight: 460 * u

    Accessible.role: Accessible.StaticText
    Accessible.name: Qt.formatDate(now, "dddd d MMMM") + ", " + Qt.formatTime(now, "HH:mm")
        + (Minimal.weatherFresh ? ", " + Minimal.weatherTemperature + " " + Minimal.weatherCondition : "")

    TextMetrics {
        id: dayMetrics
        text: poster.day
        font.family: Minimal.numeral
        font.pixelSize: poster.numberSize
    }
    Text {
        id: greetingText
        x: 6 * poster.u
        y: poster.height / 2 - 209 * poster.u - height / 2
        text: Minimal.greeting(poster.now)
        color: Minimal.text
        font.family: Minimal.soft
        font.pixelSize: 18 * poster.u
    }

    // The day number, drawn on a Canvas so the fill can fade like hyprlock's.
    Canvas {
        id: dayCanvas
        x: -poster.overshoot - dayMetrics.tightBoundingRect.x
        y: poster.height / 2 + 13 * poster.u - height / 2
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

    // All names read upwards from the same foot, including Wednesday.
    // The lock mask is 50 x 793, displayed 11 pixels wide at (79, -51).
    Text {
        id: weekday
        x: 15 * poster.u
        y: poster.height / 2 + (51 + 793 * 11 / 100 - 1) * poster.u
        transformOrigin: Item.TopLeft
        rotation: -90
        text: Qt.formatDate(poster.now, "dddd").toUpperCase()
        color: Minimal.text
        font.family: Minimal.headingSemiBold
        font.weight: Font.DemiBold
        font.pixelSize: 12.5 * poster.u
        font.letterSpacing: 10.6 * poster.u
    }

    Column {
        id: textColumn
        x: 57 * poster.u
        y: poster.height / 2 - 40 * poster.u - month.height / 2
        spacing: 0

        Text {
            id: month
            text: Qt.formatDate(poster.now, "MMMM").toUpperCase()
            color: Minimal.text
            font.family: Minimal.heading
            font.weight: Font.Bold
            font.pixelSize: 63 * poster.u
            font.letterSpacing: 1 * poster.u
        }
        Text {
            topPadding: 2 * poster.u
            leftPadding: 6 * poster.u
            text: Qt.formatTime(poster.now, "HH:mm")
            color: Minimal.text
            font.family: Minimal.headingSemiBold
            font.weight: Font.DemiBold
            font.pixelSize: 20 * poster.u
            font.letterSpacing: 3 * poster.u
        }
        Item {
            width: 1
            height: 10 * poster.u
        }
        Rectangle {
            x: 8 * poster.u
            width: 68 * poster.u
            height: Math.max(1, 2 * poster.u)
            radius: height / 2
            color: Qt.rgba(1, 1, 1, 0.55)
        }
        Item {
            width: 1
            height: 16 * poster.u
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
                font.pixelSize: 30 * poster.u
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Minimal.weatherTemperature
                color: Minimal.text
                font.family: Minimal.heading
                font.weight: Font.Bold
                font.pixelSize: 27 * poster.u
            }
        }
        Text {
            visible: Minimal.weatherFresh && text.length > 0
            topPadding: 8 * poster.u
            leftPadding: 8 * poster.u
            text: Minimal.weatherCondition
            color: Minimal.text
            font.family: Minimal.soft
            font.pixelSize: 16 * poster.u
        }
        Text {
            visible: Minimal.weatherFresh && text.length > 0
            topPadding: 4 * poster.u
            leftPadding: 8 * poster.u
            text: Minimal.weatherDetail
            color: Minimal.muted
            font.family: Minimal.soft
            font.pixelSize: 14 * poster.u
        }
    }
}
