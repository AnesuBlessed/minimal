import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

DashboardCard {
    id: root

    signal pageRequested()
    readonly property color systemAccent: SystemService.cpuPercent >= 90
        || SystemService.memoryPercent >= 90 ? Theme.error
        : SystemService.cpuPercent >= 75 || SystemService.memoryPercent >= 75
            ? Theme.warning : Theme.primary

    accent: systemAccent
    accessibleName: "Open system details"
    onActivated: root.pageRequested()

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: Theme.space2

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
            Layout.preferredHeight: 78
            Layout.minimumHeight: 72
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

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.hairline
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 42
            spacing: Theme.space1

            RowLayout {
                Layout.fillWidth: true
                Kicker {
                    Layout.fillWidth: true
                    text: "CPU load"
                    size: 8
                }
                Text {
                    text: "0–100% · last " + SystemService.historyWindowLabel
                    color: Theme.surfaceVariantText
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(7, false)
                    font.features: { "tnum": 1 }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 30
                spacing: Theme.space2

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 30
                    radius: Theme.radiusSmall
                    color: Theme.fillSubtle
                    border.width: 1
                    border.color: Theme.hairline
                    HistoryGraph {
                        objectName: "dashboard-system-history"
                        anchors.fill: parent
                        anchors.margins: Theme.space1
                        values: SystemService.cpuHistory.length > 0
                            ? SystemService.cpuHistory
                            : SystemService.cpuAvailable ? [SystemService.cpuUsage] : []
                        capacity: SystemService.historyLength
                        maxValue: 1
                        lineColor: SystemService.cpuPercent >= 90 ? Theme.error
                            : SystemService.cpuPercent >= 75 ? Theme.warning
                            : root.systemAccent
                        fillOpacity: 0.16
                        lineWidth: 1.5
                        showHead: true
                    }
                }
                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: "Up " + SystemService.uptimeLabel
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(8, false)
                    font.features: { "tnum": 1 }
                }
            }
        }
    }
}
