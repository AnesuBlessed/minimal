import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

DashboardCard {
    id: root

    signal pageRequested()
    readonly property color systemAccent: SystemService.cpuPercent >= 90
        || SystemService.memoryPercent >= 90 ? Theme.error : Theme.tertiary

    accent: systemAccent
    accessibleName: "Open system details"
    onActivated: root.pageRequested()

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: Theme.space1

        RowLayout {
            Layout.fillWidth: true

            Kicker {
                Layout.fillWidth: true
                text: "System"
            }
            Text {
                text: "Details  ›"
                color: root.systemAccent
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(9, false)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 88
            Layout.minimumHeight: 82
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
                figureSize: 18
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
                figureSize: 18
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
                figureSize: 18
                minimumRingSize: 40
                maximumRingSize: 70
            }
        }

        Item { Layout.fillHeight: true }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            spacing: Theme.space2

            HistoryGraph {
                objectName: "dashboard-system-history"
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                visible: SystemService.cpuHistory.length > 1
                values: SystemService.cpuHistory
                capacity: SystemService.historyLength
                maxValue: 1
                lineColor: SystemService.cpuPercent >= 90
                    ? Theme.error : Theme.surfaceVariantText
                fillOpacity: 0.12
                lineWidth: 1.2
                showHead: false
            }
            Text {
                visible: SystemService.cpuHistory.length <= 1
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                text: "Measuring system load"
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(8, false)
                verticalAlignment: Text.AlignVCenter
            }
            Text {
                Layout.alignment: Qt.AlignVCenter
                text: "Up " + SystemService.uptimeLabel
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Typefaces.numeral
                font.pixelSize: Config.island.expandedPixelSize(9, false)
                font.features: { "tnum": 1 }
            }
        }
    }
}
