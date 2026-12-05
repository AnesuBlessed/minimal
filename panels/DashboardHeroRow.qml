import QtQuick
import QtQuick.Layouts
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

    // Date: the header already shows the time, so this card is just the day.
    DashboardCard {
        Layout.preferredWidth: 174
        Layout.fillHeight: true
        accessibleName: "Open calendar"
        onActivated: root.pageRequested("calendar")

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Theme.space3 + 2
            spacing: 0

            DashboardLabel {
                Layout.fillWidth: true
                text: Qt.formatDate(ShellState.now, "dddd")
            }
            Item { Layout.fillHeight: true }
            Text {
                text: Qt.formatDate(ShellState.now, "d MMMM")
                color: Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(22, false)
                font.weight: Font.DemiBold
            }
            Text {
                text: Qt.formatDate(ShellState.now, "yyyy") + "  ·  Week "
                    + root.isoWeek(ShellState.now)
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                font.features: { "tnum": 1 }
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
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(30, false)
                    font.weight: Font.Medium
                    font.features: { "tnum": 1 }
                }
                Text {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    text: WeatherService.statusLabel
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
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
