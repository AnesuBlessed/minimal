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

                Text {
                    text: Qt.formatDate(root.selectedDate, "dddd")
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                    font.weight: Font.Medium
                }
                Text {
                    text: Qt.formatDate(root.selectedDate, "d")
                    Layout.topMargin: -Theme.space1
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(52, false)
                    font.weight: Font.Light
                    font.features: { "tnum": 1 }
                }
                Text {
                    text: Qt.formatDate(root.selectedDate, "MMMM yyyy")
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    Layout.topMargin: -Theme.space2
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.space1
                    Layout.preferredHeight: 1
                    color: Theme.hairline
                }

                Text {
                    text: "Schedule"
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    text: root.events.length > 0
                        ? root.events.length + " events" : "Nothing scheduled"
                    color: Theme.surfaceText
                    wrapMode: Text.WordWrap
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    text: "Calendar providers will appear here when connected."
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                }

                Item { Layout.fillHeight: true }

                Rectangle {
                    Layout.fillWidth: true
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
