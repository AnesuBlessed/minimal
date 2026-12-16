import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

DashboardCard {
    id: root

    signal pageRequested()
    readonly property bool compact: height < 240
    readonly property color systemAccent: SystemService.cpuPercent >= 90
        || SystemService.memoryPercent >= 90 ? Theme.error
        : SystemService.cpuPercent >= 75 || SystemService.memoryPercent >= 75
            ? Theme.warning : Theme.primary

    accent: systemAccent
    accessibleName: "Open system details"
    onActivated: root.pageRequested()

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.compact ? Theme.space2 : Theme.space3
        spacing: root.compact ? Theme.space1 : Theme.space2

        RowLayout {
            Layout.fillWidth: true

            Text {
                Layout.fillWidth: true
                text: "System"
                color: Theme.surfaceText
                font.family: Typefaces.headingSemiBold
                font.pixelSize: Config.island.expandedPixelSize(14, false)
                font.weight: Font.DemiBold
            }
            Text {
                text: "Details  ›"
                color: root.systemAccent
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(11, false)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 78
            Layout.minimumHeight: root.compact ? 60 : 72
            spacing: Theme.space1

            UsageRing {
                objectName: "dashboard-system-cpu"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                label: "CPU"
                icon: Icons.cpu
                available: SystemService.cpuAvailable
                level: SystemService.cpuUsage
                figureSize: 21
                minimumRingSize: 40
                maximumRingSize: 70
            }
            UsageRing {
                objectName: "dashboard-system-memory"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                label: "Memory"
                icon: Icons.memory
                available: SystemService.memoryAvailable
                level: SystemService.memoryUsage
                figureSize: 21
                minimumRingSize: 40
                maximumRingSize: 70
            }
            UsageRing {
                objectName: "dashboard-system-storage"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                label: "Disk"
                icon: Icons.hardDrive
                available: SystemService.storageAvailable
                level: SystemService.diskUsage
                figureSize: 21
                minimumRingSize: 40
                maximumRingSize: 70
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.hairline
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space1

            Text {
                Layout.fillWidth: true
                text: "CPU load"
                color: Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(12, false)
                font.weight: Font.DemiBold
            }
            Text {
                text: root.compact ? "Up " + SystemService.uptimeLabel
                    : "Last " + SystemService.historyWindowLabel
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(11, false)
            }
        }

        HistoryGraph {
            objectName: "dashboard-system-history"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: root.compact ? 24 : 44
            values: SystemService.cpuHistory.length > 0
                ? SystemService.cpuHistory
                : SystemService.cpuAvailable ? [SystemService.cpuUsage] : []
            capacity: SystemService.historyLength
            lineColor: root.systemAccent
            lineWidth: 2
        }

        Text {
            Layout.fillWidth: true
            visible: !root.compact
            text: "Up " + SystemService.uptimeLabel
            color: Theme.surfaceVariantText
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(11, false)
        }
    }
}
