import QtQuick
import QtQuick.Layouts
import "../core"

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
                // large translucent number in the accent, the month in bold
                // capitals over it, the weekday stacked down the left edge.
                Item {
                    id: hero
                    // As large as the card allows: two heavy digits are
                    // roughly 1.2 times as wide as the font size.
                    readonly property real numberSize: Math.min(
                        Config.island.expandedPixelSize(124, false),
                        Math.max(48, (width - inset) / 1.2))
                    readonly property real monthSize: Config.island.expandedPixelSize(26, false)
                    readonly property real inset: weekdayColumn.width + Theme.space2
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.max(weekdayColumn.height,
                        numberSize * 0.82 + yearText.implicitHeight)
                    Accessible.role: Accessible.StaticText
                    Accessible.name: Qt.formatDate(root.selectedDate, "dddd d MMMM yyyy")

                    Column {
                        id: weekdayColumn
                        x: 0
                        y: Math.round(hero.numberSize * 0.08)
                        spacing: 0
                        Repeater {
                            model: Qt.formatDate(root.selectedDate, "dddd").toUpperCase().split("")
                            Text {
                                required property string modelData
                                width: Config.island.expandedPixelSize(10, false)
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(9, false)
                                font.weight: Font.DemiBold
                                lineHeight: 0.92
                            }
                        }
                    }

                    Text {
                        id: dayNumber
                        x: hero.inset - Math.round(hero.numberSize * 0.04)
                        // Inter's digits start about a fifth of the size below
                        // the line top; pull them up to the card's top edge.
                        y: -Math.round(hero.numberSize * 0.18)
                        text: Qt.formatDate(root.selectedDate, "dd")
                        color: Qt.alpha(Theme.primary, Theme.dark ? 0.5 : 0.42)
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: hero.numberSize
                        font.weight: Font.Black
                        font.letterSpacing: -hero.numberSize * 0.04
                        font.features: { "tnum": 1 }
                    }

                    Text {
                        id: monthText
                        x: hero.inset + Math.round(hero.numberSize * 0.12)
                        y: Math.round(hero.numberSize * 0.38)
                        width: hero.width - x
                        height: hero.monthSize * 1.25
                        text: Qt.formatDate(root.selectedDate, "MMMM").toUpperCase()
                        color: Theme.surfaceText
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: 11
                        verticalAlignment: Text.AlignVCenter
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: hero.monthSize
                        font.weight: Font.Bold
                        font.letterSpacing: 0.6
                    }

                    Text {
                        id: yearText
                        x: hero.inset + 1
                        // Just below the digits' baseline.
                        y: Math.round(hero.numberSize * 0.82)
                        text: Qt.formatDate(root.selectedDate, "yyyy")
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                        font.weight: Font.Medium
                        font.features: { "tnum": 1 }
                    }
                }

                Item { Layout.fillHeight: true }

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
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    text: "Week " + root.isoWeek(root.selectedDate)
                        + " · Day " + root.dayOfYear(root.selectedDate)
                        + " of " + root.daysInYear(root.selectedDate.getFullYear())
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                    font.features: { "tnum": 1 }
                }
                // Shown only once a calendar source fills `events`.
                Text {
                    visible: root.events.length > 0
                    Layout.fillWidth: true
                    text: root.events.length === 1 ? "1 event" : root.events.length + " events"
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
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
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline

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
}
