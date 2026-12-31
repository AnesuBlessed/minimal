import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import "../components"
import "../core"
import "../services"

Item {
    id: root

    // An empty choice follows the current date across midnight. Explicit
    // choices survive tab changes without keeping this page or its events.
    property var calendarState: null
    property var chosenDate: null
    onCalendarStateChanged: chosenDate = calendarState?.date ?? null
    onChosenDateChanged: if (calendarState) calendarState.date = chosenDate
    readonly property date today: new Date(ShellState.now.getFullYear(),
        ShellState.now.getMonth(), ShellState.now.getDate())
    readonly property date selectedDate: chosenDate ?? today
    readonly property date displayedMonth: new Date(selectedDate.getFullYear(), selectedDate.getMonth(), 1)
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
                key: dateKey(date)
            })
        }
        return cells
    }

    function changeMonth(offset): void {
        const year = displayedMonth.getFullYear()
        const month = displayedMonth.getMonth() + offset
        const last = new Date(year, month + 1, 0).getDate()
        chosenDate = new Date(year, month, Math.min(last, selectedDate.getDate()))
    }

    // Keyboard selection walks by day or week and keeps the visible month
    // on the selected day, exactly as tapping an out-of-month cell does.
    function shiftSelected(days): void {
        chosenDate = new Date(selectedDate.getFullYear(), selectedDate.getMonth(),
            selectedDate.getDate() + days)
    }

    function dateKey(date): string {
        return Qt.formatDate(date, "yyyy-MM-dd")
    }

    // Calendar dates are local civil dates. Parsing a bare ISO date as a JS
    // timestamp would move it to the preceding day west of UTC.
    readonly property var eventsByDay: {
        const byDay = {}
        for (const entry of events) {
            if (!entry)
                continue
            let key = "undated"
            const raw = entry.date ?? entry.start
            if (raw !== undefined && raw !== null && raw !== "") {
                if (typeof raw === "string" && /^\d{4}-\d{2}-\d{2}$/.test(raw))
                    key = raw
                else if (typeof raw !== "string" || !/^\d{1,2}:\d{2}/.test(raw)) {
                    const date = new Date(raw)
                    if (!Number.isFinite(date.getTime()))
                        continue
                    key = dateKey(date)
                }
            }
            if (!byDay[key])
                byDay[key] = []
            byDay[key].push(entry)
        }
        return byDay
    }
    readonly property var selectedEvents: (eventsByDay[dateKey(selectedDate)] || [])
        .concat(eventsByDay.undated || [])

    function eventTitle(entry): string {
        return typeof entry === "string" ? entry : entry.title || entry.summary || "Event"
    }

    function eventTime(entry): string {
        const raw = entry.time ?? entry.start
        if (raw === undefined || raw === null || raw === "" || /^\d{4}-\d{2}-\d{2}$/.test(raw))
            return ""
        if (typeof raw === "string" && /^\d{1,2}:\d{2}/.test(raw))
            return raw
        const date = new Date(raw)
        return Number.isFinite(date.getTime()) ? Qt.formatTime(date, "HH:mm") : String(raw)
    }

    function returnToToday(): void {
        chosenDate = null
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
                        Math.max(1, (width - inset) / 0.85),
                        Math.max(1, height / (0.7 * stretch)))
                    readonly property real monthSize: Config.island.expandedPixelSize(26, false)
                    readonly property real inset: weekdayColumn.width + Theme.space2
                    readonly property real stretch: 1.5
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 1
                    Accessible.role: Accessible.StaticText
                    Accessible.name: Qt.formatDate(root.selectedDate, "dddd d MMMM yyyy")

                    Column {
                        id: weekdayColumn
                        x: 0
                        y: Math.max(0, Math.min(hero.height - height, Math.round(dayNumber.height * 0.3)))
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
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Back to today"
                    Accessible.onPressAction: root.returnToToday()
                    Keys.onReturnPressed: root.returnToToday()
                    Keys.onSpacePressed: root.returnToToday()
                    HoverHandler { id: todayHover }
                    TapHandler { onTapped: root.returnToToday() }
                    Behavior on color { ColorAnimation { duration: Animations.fast } }
                }
            }
        }

        Rectangle {
            id: monthPanel
            objectName: "calendar-month"
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: activeFocus ? Theme.primary : Theme.hairline
            activeFocusOnTab: true
            Accessible.role: Accessible.Pane
            Accessible.name: Qt.formatDate(root.selectedDate, "dddd d MMMM yyyy")
            Accessible.description: "Arrow keys move by day or week. Page Up and Page Down change month. Home returns to today."
            Keys.onLeftPressed: root.shiftSelected(-1)
            Keys.onRightPressed: root.shiftSelected(1)
            Keys.onUpPressed: root.shiftSelected(-7)
            Keys.onDownPressed: root.shiftSelected(7)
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
                            activeFocusOnTab: true
                            border.width: activeFocus ? 1 : 0
                            border.color: Theme.primary
                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.offset < 0 ? "Previous month" : "Next month"
                            Accessible.onPressAction: root.changeMonth(modelData.offset)
                            Keys.onReturnPressed: root.changeMonth(modelData.offset)
                            Keys.onSpacePressed: root.changeMonth(modelData.offset)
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
                        id: days
                        model: root.monthCells
                        delegate: Item {
                            id: dayCell
                            required property var modelData
                            readonly property bool isToday: modelData.date.getTime() === root.today.getTime()
                            readonly property bool selected: modelData.date.getTime() === root.selectedDate.getTime()
                            readonly property bool hasEvents: !!root.eventsByDay[modelData.key]
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            // Today is the one accent on the page; a different
                            // selected day gets a neutral disc.
                            Rectangle {
                                anchors.centerIn: parent
                                width: Math.min(parent.width, parent.height, 32)
                                height: width
                                radius: width / 2
                                color: dayCell.isToday ? Theme.primary
                                    : dayCell.selected ? Theme.fillSelected
                                    : dayHover.hovered ? Theme.fillHover
                                    : "transparent"
                                Behavior on color { ColorAnimation { duration: Animations.fast } }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: modelData.day
                                color: dayCell.isToday ? Theme.primaryText
                                    : modelData.inMonth ? Theme.surfaceText
                                    : Qt.alpha(Theme.surfaceVariantText, 0.45)
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                                font.weight: dayCell.isToday || dayCell.selected
                                    ? Font.DemiBold : Font.Normal
                                font.features: { "tnum": 1 }
                            }
                            Rectangle {
                                visible: dayCell.hasEvents
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                width: 4
                                height: 4
                                radius: 2
                                color: dayCell.isToday ? Theme.primaryText : Theme.primary
                            }
                            HoverHandler { id: dayHover }
                            TapHandler {
                                onTapped: {
                                    monthPanel.forceActiveFocus(Qt.MouseFocusReason)
                                    root.chosenDate = dayCell.modelData.date
                                }
                            }
                        }
                    }
                }

                // Reserve space under the grid instead of squeezing the date
                // poster. A full day remains scrollable without growing the page.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.hairline
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space3
                    Kicker {
                        Layout.alignment: Qt.AlignTop
                        text: root.selectedEvents.length > 0 ? "Timeline · " + root.selectedEvents.length : "Timeline"
                    }
                    Text {
                        visible: !root.selectedEvents.length
                        Layout.fillWidth: true
                        text: "Nothing scheduled"
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                    }
                    ListView {
                        id: timeline
                        objectName: "calendar-timeline"
                        visible: count > 0
                        readonly property int rowHeight: Config.island.expandedPixelSize(Theme.textSmall, false) + 8
                        Layout.fillWidth: true
                        Layout.preferredHeight: rowHeight * Math.min(count, 3)
                        model: root.selectedEvents
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        activeFocusOnTab: count > 3
                        keyNavigationEnabled: true
                        T.ScrollBar.vertical: IslandScrollBar {}
                        WheelScrollHandler { scrollArea: timeline }

                        delegate: RowLayout {
                            required property var modelData
                            required property int index
                            width: timeline.width - Theme.space2
                            height: timeline.rowHeight
                            spacing: Theme.space2

                            Rectangle {
                                Layout.preferredWidth: 5
                                Layout.preferredHeight: 5
                                radius: 2.5
                                color: Theme.primary
                            }
                            Text {
                                Layout.preferredWidth: Config.island.expandedPixelSize(48, false)
                                text: root.eventTime(modelData)
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                                font.features: { "tnum": 1 }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.eventTitle(modelData)
                                textFormat: Text.PlainText
                                color: timeline.activeFocus && index === timeline.currentIndex
                                    ? Theme.primary : Theme.surfaceText
                                elide: Text.ElideRight
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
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
