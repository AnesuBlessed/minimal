import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

Item {
    id: root

    property date displayedMonth: new Date(ShellState.now.getFullYear(),
        ShellState.now.getMonth(), 1)
    property date selectedDate: new Date(ShellState.now.getFullYear(),
        ShellState.now.getMonth(), ShellState.now.getDate())
    // Future calendar providers can populate this without changing the month UI.
    property var events: []

    function isoWeek(date): int {
        const d = new Date(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()))
        const day = d.getUTCDay() || 7
        d.setUTCDate(d.getUTCDate() + 4 - day)
        const yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1))
        return Math.ceil(((d - yearStart) / 86400000 + 1) / 7)
    }
    function dayOfYear(date): int {
        return Math.round((Date.UTC(date.getFullYear(), date.getMonth(), date.getDate())
            - Date.UTC(date.getFullYear(), 0, 1)) / 86400000) + 1
    }
    function daysInYear(year): int {
        return (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0 ? 366 : 365
    }
    function relativeDay(date): string {
        const today = Date.UTC(ShellState.now.getFullYear(), ShellState.now.getMonth(), ShellState.now.getDate())
        const diff = Math.round((Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()) - today) / 86400000)
        if (diff === 0) return "Today"
        if (diff === 1) return "Tomorrow"
        if (diff === -1) return "Yesterday"
        return diff > 0 ? "In " + diff + " days" : Math.abs(diff) + " days ago"
    }
    // "Weekend in 3 days", "Weekend tomorrow", "It's the weekend".
    function weekendLabel(date): string {
        const weekday = date.getDay()
        if (weekday === 0 || weekday === 6)
            return "It's the weekend"
        const days = 6 - weekday
        return days === 1 ? "Weekend tomorrow" : "Weekend in " + days + " days"
    }
    readonly property bool selectedIsToday: sameDay(selectedDate, ShellState.now)
    readonly property real yearProgress: dayOfYear(selectedDate) / daysInYear(selectedDate.getFullYear())
    readonly property var weekdayLabels: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    readonly property var monthCells: buildMonthCells()

    function sameDay(first, second): bool {
        return first.getFullYear() === second.getFullYear()
            && first.getMonth() === second.getMonth()
            && first.getDate() === second.getDate()
    }

    function buildMonthCells(): var {
        const year = displayedMonth.getFullYear()
        const month = displayedMonth.getMonth()
        const firstWeekday = new Date(year, month, 1).getDay()
        const cells = []
        for (let index = 0; index < 42; index++) {
            const date = new Date(year, month, index - firstWeekday + 1)
            cells.push({
                date: date,
                day: date.getDate(),
                inMonth: date.getMonth() === month,
                today: sameDay(date, ShellState.now),
                selected: sameDay(date, selectedDate)
            })
        }
        return cells
    }

    function changeMonth(offset): void {
        displayedMonth = new Date(displayedMonth.getFullYear(),
            displayedMonth.getMonth() + offset, 1)
    }

    // Keyboard selection walks by day or week and keeps the visible month
    // on the selected day, exactly as tapping an out-of-month cell does.
    function shiftSelected(days): void {
        const next = new Date(selectedDate.getFullYear(), selectedDate.getMonth(),
            selectedDate.getDate() + days)
        selectedDate = next
        if (next.getMonth() !== displayedMonth.getMonth()
                || next.getFullYear() !== displayedMonth.getFullYear())
            displayedMonth = new Date(next.getFullYear(), next.getMonth(), 1)
    }

    // Entries arrive in whatever shape a future calendar source produces:
    // a plain title, or an object with title/summary, an optional time and
    // an optional date. Anything without a date counts for the selected
    // day, matching the count this page has always shown.
    function eventTitle(entry): string {
        if (typeof entry === "string")
            return entry
        return entry?.title || entry?.summary || "Event"
    }
    function eventTime(entry): string {
        if (!entry || typeof entry !== "object")
            return ""
        const raw = entry.time || entry.start || ""
        return raw ? String(raw) : ""
    }
    readonly property var selectedEvents: root.events.filter(entry => {
        if (!entry || typeof entry !== "object" || !entry.date)
            return true
        const when = new Date(entry.date)
        return Number.isFinite(when.getTime()) && sameDay(when, selectedDate)
    })

    function returnToToday(): void {
        selectedDate = new Date(ShellState.now.getFullYear(),
            ShellState.now.getMonth(), ShellState.now.getDate())
        displayedMonth = new Date(ShellState.now.getFullYear(),
            ShellState.now.getMonth(), 1)
    }

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space3

        Rectangle {
            Layout.preferredWidth: 188
            Layout.fillHeight: true
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space4
                spacing: Theme.space2

                // The selected day as a poster, matching the lock screen: a
                // tall number in the accent (Bebas Neue) that fades out
                // towards the bottom, the month in wide bold capitals over it
                // and the weekday stacked down the left edge (Montserrat).
                Item {
                    id: hero
                    // As large as the card allows: Bebas Neue's two digits are
                    // about 0.85 times as wide as the font size.
                    readonly property real numberSize: Math.min(
                        Config.island.expandedPixelSize(200, false),
                        Math.max(56, (width - inset) / 0.85))
                    readonly property real monthSize: Config.island.expandedPixelSize(26, false)
                    readonly property real inset: weekdayColumn.width + Theme.space2
                    readonly property real stretch: 1.5
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.max(weekdayColumn.y + weekdayColumn.height,
                        dayNumber.height, yearText.y + yearText.implicitHeight)
                    Accessible.role: Accessible.StaticText
                    Accessible.name: Qt.formatDate(root.selectedDate, "dddd d MMMM yyyy")

                    Column {
                        id: weekdayColumn
                        x: 0
                        y: Math.round(dayNumber.height * 0.3)
                        spacing: 0
                        Repeater {
                            model: Qt.formatDate(root.selectedDate, "dddd").toUpperCase().split("")
                            Text {
                                required property string modelData
                                width: Config.island.expandedPixelSize(10, false)
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData
                                color: Theme.surfaceVariantText
                                font.family: Typefaces.headingSemiBold
                                font.pixelSize: Config.island.expandedPixelSize(9, false)
                                font.weight: Font.DemiBold
                                lineHeight: 0.92
                            }
                        }
                    }

                    PosterNumber {
                        id: dayNumber
                        x: hero.inset - Math.round(hero.numberSize * 0.02)
                        y: 0
                        text: Qt.formatDate(root.selectedDate, "dd")
                        pixelSize: hero.numberSize
                        stretch: hero.stretch
                        color: Qt.alpha(Theme.primary, Theme.dark ? 0.62 : 0.5)
                    }

                    Text {
                        id: monthText
                        x: hero.inset + Math.round(hero.numberSize * 0.16)
                        y: Math.round(dayNumber.height * 0.3)
                        width: hero.width - x
                        height: hero.monthSize * 1.25
                        text: Qt.formatDate(root.selectedDate, "MMMM").toUpperCase()
                        color: Theme.surfaceText
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: 11
                        verticalAlignment: Text.AlignVCenter
                        font.family: Typefaces.heading
                        font.pixelSize: hero.monthSize
                        font.weight: Font.Bold
                        font.letterSpacing: 1
                    }

                    Text {
                        id: yearText
                        x: monthText.x + 2
                        // Under the month, over the fading lower half.
                        y: Math.round(monthText.y + monthText.height + Theme.space1)
                        text: Qt.formatDate(root.selectedDate, "yyyy")
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.headingSemiBold
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        font.weight: Font.DemiBold
                        font.letterSpacing: 2
                    }
                }

                Item { Layout.fillHeight: true }

                // A few facts about the day in the space under the poster:
                // the sun (today, from the weather), the weekend and how far
                // through the year it is.
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    DayFact {
                        objectName: "calendar-sun"
                        visible: root.selectedIsToday && WeatherService.available
                            && WeatherService.sunrise.length > 0
                        icon: Icons.sunrise
                        text: WeatherService.sunrise + "  ·  " + WeatherService.sunset
                    }
                    DayFact {
                        objectName: "calendar-weekend"
                        icon: Icons.coffee
                        text: root.weekendLabel(root.selectedDate)
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        RowLayout {
                            Layout.fillWidth: true
                            Kicker {
                                Layout.fillWidth: true
                                text: "Week " + root.isoWeek(root.selectedDate)
                            }
                            Text {
                                text: "Year " + Math.floor(root.yearProgress * 100) + "%"
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                                font.features: { "tnum": 1 }
                            }
                        }
                        LevelTrack {
                            objectName: "calendar-year-progress"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 3
                            value: root.yearProgress
                            accent: Qt.alpha(Theme.primary, 0.8)
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.space1
                    Layout.preferredHeight: 1
                    color: Theme.hairline
                }

                Text {
                    Layout.fillWidth: true
                    text: root.relativeDay(root.selectedDate)
                    color: Theme.surfaceText
                    font.family: Typefaces.softMedium
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall + 1, false)
                    font.weight: Font.Medium
                }
                // The selected day's timeline. Until a calendar source
                // fills `events` it is an honest empty state: the day's
                // facts above (sun, weekend, year) are what a date with
                // nothing in it still has to say.
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space1

                    Kicker { text: "Timeline" }
                    Repeater {
                        model: Math.min(root.selectedEvents.length, 4)
                        delegate: RowLayout {
                            required property int index
                            readonly property var entry: root.selectedEvents[index]
                            Layout.fillWidth: true
                            spacing: Theme.space2

                            Rectangle {
                                Layout.preferredWidth: 5
                                Layout.preferredHeight: 5
                                Layout.alignment: Qt.AlignTop | Qt.AlignHCenter
                                Layout.topMargin: 4
                                radius: 2.5
                                color: Theme.primary
                            }
                            Text {
                                Layout.preferredWidth: 44
                                visible: text.length > 0
                                text: root.eventTime(entry)
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                                font.features: { "tnum": 1 }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.eventTitle(entry)
                                color: Theme.surfaceText
                                elide: Text.ElideRight
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                            }
                        }
                    }
                    Text {
                        visible: root.selectedEvents.length === 0
                        Layout.fillWidth: true
                        text: "Nothing scheduled"
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.space1
                    Layout.preferredHeight: 30
                    // Only useful once you have wandered away from today.
                    visible: !root.sameDay(root.selectedDate, ShellState.now)
                        || root.displayedMonth.getMonth() !== ShellState.now.getMonth()
                        || root.displayedMonth.getFullYear() !== ShellState.now.getFullYear()
                    radius: Theme.radiusSmall
                    color: todayHover.hovered ? Theme.fillSelected : Theme.fillHover
                    Text {
                        anchors.centerIn: parent
                        text: "Back to today"
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        font.weight: Font.Medium
                    }
                    HoverHandler { id: todayHover }
                    TapHandler { onTapped: root.returnToToday() }
                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }
            }
        }

        Rectangle {
            id: monthPanel
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: activeFocus ? Theme.primary : Theme.hairline
            activeFocusOnTab: true
            Accessible.role: Accessible.StaticText
            Accessible.name: Qt.formatDate(root.displayedMonth, "MMMM yyyy")
            Accessible.description: "Arrow keys move the selected day, Home returns to today"
            Keys.onLeftPressed: root.shiftSelected(-1)
            Keys.onRightPressed: root.shiftSelected(1)
            Keys.onUpPressed: root.shiftSelected(-7)
            Keys.onDownPressed: root.shiftSelected(7)
            // Qt's Keys type has no Home/PageUp/PageDown signals; the
            // generic handler covers them.
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Home) {
                    root.returnToToday()
                    event.accepted = true
                } else if (event.key === Qt.Key_PageUp) {
                    root.changeMonth(-1)
                    event.accepted = true
                } else if (event.key === Qt.Key_PageDown) {
                    root.changeMonth(1)
                    event.accepted = true
                }
            }
            Behavior on border.color { ColorAnimation { duration: Animations.fast } }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space4
                spacing: Theme.space2

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30

                    Text {
                        Layout.fillWidth: true
                        text: Qt.formatDate(root.displayedMonth, "MMMM yyyy")
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textBody + 1, false)
                        font.weight: Font.DemiBold
                    }
                    Repeater {
                        model: [
                            { icon: Icons.chevronLeft, offset: -1 },
                            { icon: Icons.chevronRight, offset: 1 }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.preferredWidth: 28
                            Layout.preferredHeight: 28
                            radius: width / 2
                            color: monthHover.hovered ? Theme.fillHover : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: modelData.icon
                                color: Theme.surfaceVariantText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(16, true)
                            }
                            HoverHandler { id: monthHover }
                            TapHandler { onTapped: root.changeMonth(modelData.offset) }
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 18
                    columns: 7
                    columnSpacing: 4
                    Repeater {
                        model: root.weekdayLabels
                        delegate: Text {
                            required property string modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            horizontalAlignment: Text.AlignHCenter
                            text: modelData
                            color: Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    columns: 7
                    rows: 6
                    columnSpacing: 4
                    rowSpacing: 4

                    Repeater {
                        model: root.monthCells
                        delegate: Rectangle {
                            id: dayCell
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            color: "transparent"

                            // Today is the one accent on the page; a different
                            // selected day gets a neutral disc.
                            Rectangle {
                                anchors.centerIn: parent
                                width: Math.min(parent.width, parent.height, 32)
                                height: width
                                radius: width / 2
                                color: dayCell.modelData.today ? Theme.primary
                                    : dayCell.modelData.selected ? Theme.fillSelected
                                    : dayHover.hovered ? Theme.fillHover
                                    : "transparent"
                                Behavior on color { ColorAnimation { duration: Animations.fast } }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: modelData.day
                                color: modelData.today ? Theme.primaryText
                                    : modelData.inMonth ? Theme.surfaceText
                                    : Qt.alpha(Theme.surfaceVariantText, 0.45)
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                                font.weight: modelData.today || modelData.selected
                                    ? Font.DemiBold : Font.Normal
                                font.features: { "tnum": 1 }
                            }
                            HoverHandler { id: dayHover }
                            TapHandler {
                                onTapped: {
                                    root.selectedDate = dayCell.modelData.date
                                    if (!dayCell.modelData.inMonth)
                                        root.displayedMonth = new Date(
                                            dayCell.modelData.date.getFullYear(),
                                            dayCell.modelData.date.getMonth(), 1)
                                }
                            }
                            Behavior on color {
                                ColorAnimation { duration: Animations.fast }
                            }
                        }
                    }
                }
            }
        }
    }

    component DayFact: RowLayout {
        id: fact
        property string icon: ""
        property string text: ""
        Layout.fillWidth: true
        spacing: Theme.space2
        Accessible.role: Accessible.StaticText
        Accessible.name: text
        Text {
            text: fact.icon
            color: Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall - 2, true)
        }
        Text {
            Layout.fillWidth: true
            text: fact.text
            color: Theme.surfaceText
            elide: Text.ElideRight
            font.family: Typefaces.soft
            font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
            font.features: { "tnum": 1 }
        }
    }
}
