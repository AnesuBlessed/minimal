import QtQuick
import QtQuick.Layouts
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

    // Opening the center is the "seen" moment: the bell/chip clear here.
    onVisibleChanged: if (visible) NotificationService.markAllRead()
    Component.onCompleted: if (visible) NotificationService.markAllRead()

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space1

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space1

            ColumnLayout {
                spacing: 0

                // Poster masthead: Bebas title over a tracked count.
                Text {
                    text: "Notifications"
                    color: Theme.surfaceText
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(24, false)
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 0.8
                    lineHeightMode: Text.ProportionalHeight
                    lineHeight: 0.9
                }

                Text {
                    text: NotificationService.count === 0 ? "Nothing new"
                        : NotificationService.count === 1
                            ? "1 recent item" : NotificationService.count + " recent items"
                    color: Theme.surfaceVariantText
                    font.family: Typefaces.headingSemiBold
                    font.weight: Font.DemiBold
                    font.pixelSize: Config.island.expandedPixelSize(7, false)
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.1
                    font.features: { "tnum": 1 }
                }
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
                    font.family: Typefaces.softMedium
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
                        font.family: Typefaces.softMedium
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
            spacing: Theme.space1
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
                width: historyList.width
                spacing: Theme.space1

                Text {
                    visible: historyRow.startsGroup
                    topPadding: historyRow.index > 0 ? Theme.space2 : 0
                    leftPadding: 2
                    text: historyRow.group
                    color: Theme.surfaceVariantText
                    font.family: Typefaces.headingSemiBold
                    font.weight: Font.DemiBold
                    font.pixelSize: Config.island.expandedPixelSize(8, false)
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.2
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
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(26, false)
                    font.capitalization: Font.AllUppercase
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
