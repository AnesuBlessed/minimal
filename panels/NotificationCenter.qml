import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import "../components"
import "../core"
import "../services"

// The notification history, newest first, under "Today", "Yesterday" and
// "Earlier" headings. Cards from the same app in a row stack (the app name
// is shown once).
Item {
    id: root

    // "Today" / "Yesterday" / "Earlier" for a timestamp, against `now`.
    function dayGroup(timestamp: real, now): string {
        const start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
        if (timestamp >= start)
            return "Today"
        if (timestamp >= start - 86400000)
            return "Yesterday"
        return "Earlier"
    }

    // How many in a row come from one app, starting at `index`: the cards
    // below stack under one app name, and the group header says how deep
    // the stack runs.
    function appRunLength(index: int): int {
        const app = NotificationService.history[index]?.appName || ""
        let count = 1
        while (index + count < NotificationService.history.length
                && (NotificationService.history[index + count]?.appName || "") === app)
            count += 1
        return count
    }

    // Opening the center is the "seen" moment: the bell/chip clear here.
    onVisibleChanged: if (visible) NotificationService.markAllRead()
    Component.onCompleted: if (visible) NotificationService.markAllRead()

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space2

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space1

            Text {
                text: "Notifications"
                color: Theme.surfaceText
                font.family: Typefaces.heading
                font.pixelSize: Config.island.expandedPixelSize(18, false)
                font.weight: Font.Bold
            }
            Text {
                visible: NotificationService.count > 0
                text: NotificationService.count
                color: Theme.primary
                font.family: Typefaces.numeral
                font.pixelSize: Config.island.expandedPixelSize(20, false)
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                visible: NotificationService.count > 0
                Layout.preferredWidth: clearLabel.implicitWidth + Theme.space3 * 2
                Layout.preferredHeight: 30
                radius: height / 2
                color: clearHover.hovered ? Qt.alpha(Theme.error, 0.14) : Theme.fillSubtle
                border.width: 1
                border.color: clearHover.hovered ? Qt.alpha(Theme.error, 0.38) : Theme.hairline

                Text {
                    id: clearLabel
                    anchors.centerIn: parent
                    text: "Clear all"
                    color: clearHover.hovered ? Theme.error : Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(11, false)
                    font.weight: Font.Medium
                }

                HoverHandler { id: clearHover }
                TapHandler { onTapped: NotificationService.clearHistory() }
                Behavior on color { ColorAnimation { duration: Animations.fast } }
            }

            Rectangle {
                Layout.preferredWidth: dndContent.implicitWidth + Theme.space3 * 2
                Layout.preferredHeight: 30
                radius: height / 2
                // On is an inverted pill, the same language as the control tiles.
                color: NotificationService.doNotDisturb ? Theme.surfaceText
                    : dndHover.hovered ? Theme.fillHover : Theme.fillSubtle
                border.width: 1
                border.color: Theme.hairline

                RowLayout {
                    id: dndContent
                    anchors.centerIn: parent
                    spacing: Theme.space1

                    Text {
                        text: NotificationService.doNotDisturb ? Icons.moon : Icons.bell
                        color: NotificationService.doNotDisturb ? Theme.surface : Theme.surfaceText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                    }

                    Text {
                        text: NotificationService.doNotDisturb ? "Do Not Disturb on" : "Do Not Disturb off"
                        color: NotificationService.doNotDisturb ? Theme.surface : Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(11, false)
                        font.weight: Font.Medium
                    }
                }

                HoverHandler { id: dndHover }
                TapHandler { onTapped: NotificationService.toggleDoNotDisturb() }
                Behavior on color { ColorAnimation { duration: Animations.fast } }
            }
        }

        ListView {
            id: historyList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: Theme.space2
            boundsBehavior: Flickable.StopAtBounds
            T.ScrollBar.vertical: IslandScrollBar {}
            model: NotificationService.history

            WheelScrollHandler { scrollArea: historyList }

            delegate: Column {
                id: historyRow
                required property var modelData
                required property int index
                readonly property var previous: index > 0 ? NotificationService.history[index - 1] : null
                readonly property string group: root.dayGroup(modelData?.timestamp || 0, ShellState.now)
                readonly property bool startsGroup: !previous
                    || root.dayGroup(previous.timestamp || 0, ShellState.now) !== group
                width: historyList.width - Theme.space2
                spacing: Theme.space1

                Item {
                    visible: historyRow.startsGroup
                    width: historyRow.width
                    height: headerRow.implicitHeight
                        + (historyRow.index > 0 ? Theme.space2 : 0)

                    Row {
                        id: headerRow
                        y: historyRow.index > 0 ? Theme.space2 : 0
                        x: 2
                        spacing: Theme.space1

                        Text {
                            text: historyRow.group
                            color: Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.weight: Font.DemiBold
                            font.pixelSize: Config.island.expandedPixelSize(11, false)
                            font.letterSpacing: 0.4
                        }
                        Text {
                            readonly property int run: root.appRunLength(historyRow.index)
                            visible: run > 1
                            text: "· " + run + " from "
                                + (historyRow.modelData?.appName || "one app")
                            color: Qt.alpha(Theme.surfaceVariantText, 0.75)
                            elide: Text.ElideRight
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(11, false)
                            font.features: { "tnum": 1 }
                        }
                    }
                }
                NotificationCard {
                    width: historyRow.width
                    entry: historyRow.modelData
                    continued: !historyRow.startsGroup && !!historyRow.previous
                        && (historyRow.previous.appName || "") === (historyRow.modelData?.appName || "")
                }
            }

            Column {
                anchors.centerIn: parent
                visible: NotificationService.count === 0
                spacing: Theme.space1

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: NotificationService.doNotDisturb ? Icons.moon : Icons.bell
                    color: Qt.alpha(Theme.surfaceVariantText, 0.6)
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(22, true)
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: NotificationService.doNotDisturb ? "Quiet mode" : "All quiet"
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(20, false)
                    font.letterSpacing: 1
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: NotificationService.doNotDisturb
                        ? "Alerts are held until you turn it off" : "You're all caught up"
                    color: Theme.surfaceVariantText
                    font.family: Typefaces.soft
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                }
            }
        }
    }
}
