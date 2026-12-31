import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

RowLayout {
    id: root

    signal pageRequested(string page)
    spacing: Theme.space2

    readonly property var latestNotification: NotificationService.history.length > 0
        ? NotificationService.history[0] : null

    function isoWeek(date): int {
        const d = new Date(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()))
        const day = d.getUTCDay() || 7
        d.setUTCDate(d.getUTCDate() + 4 - day)
        const yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1))
        return Math.ceil(((d - yearStart) / 86400000 + 1) / 7)
    }

    function timeAgo(timestamp, now): string {
        if (!timestamp)
            return ""
        const minutes = Math.max(0, Math.floor((now.getTime() - timestamp) / 60000))
        if (minutes < 1)
            return "Now"
        if (minutes < 60)
            return minutes + "m"
        const hours = Math.floor(minutes / 60)
        return hours < 24 ? hours + "h" : Math.floor(hours / 24) + "d"
    }

    // Keep the clock and week in their own column beside the day poster.
    DashboardCard {
        id: dateCard
        Layout.preferredWidth: 196
        Layout.fillHeight: true
        accessibleName: "Open calendar, " + ShellState.time + ", "
            + Qt.formatDate(ShellState.now, "dddd d MMMM")
        onActivated: root.pageRequested("calendar")

        Item {
            id: poster
            anchors.fill: parent
            anchors.leftMargin: Theme.space3
            anchors.rightMargin: Theme.space3
            anchors.topMargin: Theme.space2
            anchors.bottomMargin: Theme.space2
            clip: true

            PosterNumber {
                id: dayNumber
                anchors.verticalCenter: parent.verticalCenter
                text: Qt.formatDate(ShellState.now, "dd")
                pixelSize: Math.max(1, Math.min(poster.width * 0.45, poster.height * 0.92))
                stretch: 1.32
                fadeFrom: 0.3
                fadeTo: 1
                color: Qt.alpha(Theme.primary, Theme.dark ? 0.72 : 0.58)
            }

            // The hero row is fixed at 104 logical pixels. Bound the four
            // lines as a group even at large text scales and in 12-hour mode.
            Column {
                id: dateLines
                objectName: "dashboard-date-lines"
                anchors.left: dayNumber.right
                anchors.leftMargin: Theme.space2
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: Math.min(84, parent.height)

                component Line: Text {
                    width: parent.width
                    verticalAlignment: Text.AlignVCenter
                    fontSizeMode: Text.Fit
                    minimumPixelSize: 9
                    maximumLineCount: 1
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                }

                Line {
                    objectName: "dashboard-clock"
                    height: Math.round(dateLines.height * 0.38)
                    text: ShellState.time
                    color: Theme.surfaceText
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(28, false)
                    font.letterSpacing: 0.8
                    font.features: { "tnum": 1 }
                }
                Line {
                    height: Math.round(dateLines.height * 0.18)
                    text: Qt.formatDate(ShellState.now, "dddd").toUpperCase()
                    font.family: Typefaces.headingSemiBold
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption - 1, false)
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1
                }
                Line {
                    height: Math.round(dateLines.height * 0.25)
                    text: Qt.formatDate(ShellState.now, "MMMM").toUpperCase()
                    color: Theme.surfaceText
                    font.family: Typefaces.heading
                    font.pixelSize: Config.island.expandedPixelSize(17, false)
                    font.weight: Font.Bold
                    font.letterSpacing: 0.6
                }
                Line {
                    objectName: "dashboard-week"
                    height: Math.floor(dateLines.height * 0.19)
                    text: Qt.formatDate(ShellState.now, "yyyy") + "  ·  Week "
                        + root.isoWeek(ShellState.now)
                    font.family: Typefaces.soft
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption + 1, false)
                }
            }
        }
    }

    DashboardCard {
        Layout.fillWidth: true
        Layout.fillHeight: true
        accessibleName: "Open weather"
        onActivated: root.pageRequested("weather")

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Theme.space3 + 2
            spacing: 0

            DashboardLabel {
                Layout.fillWidth: true
                text: Config.weather.locationName || "Weather"
                trailing: WeatherService.available ? WeatherService.highLowLabel : ""
            }
            Item { Layout.fillHeight: true }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space3
                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: WeatherService.available ? WeatherService.icon : Icons.cloud
                    color: Theme.surfaceText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(28, true)
                }
                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: WeatherService.available
                        ? WeatherService.temperatureLabel : "—"
                    color: Theme.surfaceText
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(44, false)
                    font.letterSpacing: 0.5
                }
                // The condition, then what the next hours bring.
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 1
                    Text {
                        Layout.fillWidth: true
                        text: WeatherService.statusLabel
                        color: WeatherService.available ? Theme.surfaceText : Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.softMedium
                        font.weight: Font.Medium
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
                    }
                    Text {
                        Layout.fillWidth: true
                        objectName: "dashboard-weather-outlook"
                        visible: WeatherService.available && text.length > 0
                        text: WeatherService.outlook
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption + 1, false)
                    }
                }
            }
        }
    }

    DashboardCard {
        Layout.preferredWidth: 184
        Layout.fillHeight: true
        accessibleName: "Open notifications, " + NotificationService.unread + " unread"
        onActivated: root.pageRequested("notifications")

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Theme.space3 + 2
            spacing: 2

            DashboardLabel {
                Layout.fillWidth: true
                text: NotificationService.doNotDisturb ? "Do not disturb" : "Notifications"
                trailing: NotificationService.unread > 0
                    ? NotificationService.unread + " new" : ""
                trailingColor: Theme.primary
            }
            Item { Layout.fillHeight: true }
            Text {
                Layout.fillWidth: true
                text: root.latestNotification?.title || "You're all caught up"
                color: Theme.surfaceText
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                font.weight: Font.Medium
            }
            Text {
                Layout.fillWidth: true
                text: root.latestNotification
                    ? root.latestNotification.appName + " · "
                        + root.timeAgo(root.latestNotification.timestamp, ShellState.now)
                    : "Nothing new"
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            }
        }
    }
}
