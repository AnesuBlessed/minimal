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

    // Date as a small poster, echoing the Calendar page and the lock
    // screen: a big translucent day number (Bebas Neue) with the weekday,
    // month and week laid over its right half. The header shows the time.
    DashboardCard {
        id: dateCard
        Layout.preferredWidth: 196
        Layout.fillHeight: true
        accessibleName: "Open calendar, " + Qt.formatDate(ShellState.now, "dddd d MMMM")
        onActivated: root.pageRequested("calendar")

        Item {
            id: poster
            anchors.fill: parent
            anchors.margins: Theme.space3 + 2
            clip: true

            // Bebas Neue's digits are 0.7 of the font size tall. Size them
            // to the card and centre them by their baseline, which does not
            // depend on how the platform reads the font's ascent.
            readonly property real numberSize: Math.min(
                Config.island.expandedPixelSize(120, false), height / 0.76)

            Text {
                id: dayNumber
                x: -Math.round(poster.numberSize * 0.02)
                y: Math.round((poster.height + poster.numberSize * 0.7) / 2
                    - baselineOffset)
                text: Qt.formatDate(ShellState.now, "dd")
                color: Qt.alpha(Theme.primary, Theme.dark ? 0.5 : 0.42)
                font.family: Typefaces.numeral
                font.pixelSize: poster.numberSize
                font.letterSpacing: poster.numberSize * 0.01
            }

            ColumnLayout {
                anchors.left: parent.left
                anchors.leftMargin: Math.round(dayNumber.implicitWidth * 0.6)
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Math.round(poster.numberSize * 0.04)
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: Qt.formatDate(ShellState.now, "dddd").toUpperCase()
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Typefaces.headingSemiBold
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption - 1, false)
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.5
                }
                Text {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Config.island.expandedPixelSize(24, false)
                    text: Qt.formatDate(ShellState.now, "MMMM").toUpperCase()
                    color: Theme.surfaceText
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 11
                    verticalAlignment: Text.AlignVCenter
                    font.family: Typefaces.heading
                    font.pixelSize: Config.island.expandedPixelSize(19, false)
                    font.weight: Font.Bold
                    font.letterSpacing: 0.6
                }
                Text {
                    Layout.fillWidth: true
                    text: Qt.formatDate(ShellState.now, "yyyy") + "  ·  Week "
                        + root.isoWeek(ShellState.now)
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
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
