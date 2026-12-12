import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

Item {
    id: root

    readonly property var primaryDisplay: HyprlandService.primaryMonitor
    readonly property string displayResolution: {
        const width = Number(primaryDisplay?.width)
        const height = Number(primaryDisplay?.height)
        return Number.isFinite(width) && width > 0
                && Number.isFinite(height) && height > 0
            ? Math.round(width) + " × " + Math.round(height)
            : "Unavailable"
    }
    readonly property string batteryHealthLabel: {
        if (!BatteryService.available) {
            if (BatteryService.ups)
                return "UPS · " + Math.round(BatteryService.ups.percentage * 100) + "%"
            return "Not present"
        }
        if (BatteryService.healthAvailable)
            return BatteryService.healthPercentageInt + "% health · "
                + BatteryService.healthLabel
        return "Health unavailable · " + BatteryService.percentageInt + "% charge"
    }
    readonly property real rowHeight: Math.max(1,
        (height - Theme.space2) / 2)

    GridLayout {
        anchors.fill: parent
        columns: 2
        columnSpacing: Theme.space2
        rowSpacing: Theme.space2

        MetricPanel {
            id: processorPanel
            objectName: "system-processor-panel"
            Layout.row: 0
            Layout.column: 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: 120
            Layout.preferredWidth: Math.max(1, (root.width - Theme.space2) / 2)
            Layout.preferredHeight: root.rowHeight

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space3
                spacing: Theme.space1

                RowLayout {
                    Layout.fillWidth: true
                    Kicker {
                        Layout.fillWidth: true
                        text: "Processor"
                    }
                    Text {
                        text: SystemService.temperatureAvailable
                            ? SystemService.temperatureInt + "°C" : "Live"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textCaption, false)
                        font.features: { "tnum": 1 }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Config.island.expandedPixelSize(38, false)
                    spacing: Theme.space2

                    Text {
                        objectName: "system-cpu-now"
                        text: SystemService.cpuAvailable
                            ? SystemService.cpuPercent + "%" : "—"
                        color: SystemService.cpuPercent >= 90
                            ? Theme.error : Theme.surfaceText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(30, false)
                        font.weight: Font.DemiBold
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        Layout.fillWidth: true
                        text: SystemService.cpuModel
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Config.island.expandedPixelSize(8, false)
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(10, false)
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 40

                    HistoryGraph {
                        id: cpuHistoryGraph
                        objectName: "system-cpu-history"
                        anchors.fill: parent
                        anchors.rightMargin: 28
                        values: SystemService.cpuHistory
                        capacity: SystemService.historyLength
                        maxValue: 1
                        lineColor: SystemService.cpuPercent >= 90
                            ? Theme.error : Theme.surfaceText
                        fillOpacity: 0.16
                        lineWidth: 1.5
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.top: parent.top
                        text: "75%"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(7, false)
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: "50%"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(7, false)
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        text: "25%"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(7, false)
                    }
                    Text {
                        anchors.centerIn: cpuHistoryGraph
                        visible: SystemService.cpuHistory.length < 2
                        text: SystemService.cpuAvailable
                            ? "Measuring processor load" : "Waiting for CPU samples"
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textCaption, false)
                    }
                }
            }
        }

        MetricPanel {
            id: usagePanel
            objectName: "system-usage-panel"
            Layout.row: 0
            Layout.column: 1
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: 120
            Layout.preferredWidth: Math.max(1, (root.width - Theme.space2) / 2)
            Layout.preferredHeight: root.rowHeight

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space3
                spacing: Theme.space2

                RowLayout {
                    Layout.fillWidth: true
                    Kicker {
                        Layout.fillWidth: true
                        text: "Usage"
                    }
                    Text {
                        text: "Live"
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textCaption, false)
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: Theme.space1

                    UsageRing {
                        objectName: "system-usage-cpu"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        label: "CPU"
                        icon: Icons.cpu
                        available: SystemService.cpuAvailable
                        level: SystemService.cpuUsage
                        figureSize: 20
                        minimumRingSize: 44
                        maximumRingSize: 78
                    }
                    UsageRing {
                        objectName: "system-usage-memory"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        label: "Memory"
                        icon: Icons.memory
                        available: SystemService.memoryAvailable
                        level: SystemService.memoryUsage
                        detail: SystemService.memoryAvailable
                            ? SystemService.memoryLabel : "No data"
                        figureSize: 20
                        minimumRingSize: 44
                        maximumRingSize: 78
                    }
                    UsageRing {
                        objectName: "system-usage-storage"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        label: "Storage"
                        icon: Icons.hardDrive
                        available: SystemService.storageAvailable
                        level: SystemService.diskUsage
                        detail: SystemService.storageAvailable
                            ? SystemService.diskLabel : "No data"
                        figureSize: 20
                        minimumRingSize: 44
                        maximumRingSize: 78
                    }
                }
            }
        }

        MetricPanel {
            id: networkPanel
            objectName: "system-network-panel"
            Layout.row: 1
            Layout.column: 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: 120
            Layout.preferredWidth: Math.max(1, (root.width - Theme.space2) / 2)
            Layout.preferredHeight: root.rowHeight

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space3
                spacing: Theme.space1

                RowLayout {
                    Layout.fillWidth: true
                    Kicker {
                        Layout.fillWidth: true
                        text: "Network"
                    }
                    Text {
                        text: SystemService.networkInterface.length > 0
                            ? SystemService.networkInterface : "Waiting for samples"
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textCaption, false)
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space3

                    Text {
                        text: "↓ " + (SystemService.networkAvailable
                            ? SystemService.downRateLabel : "—")
                        color: Theme.surfaceText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textBody, false)
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        text: "↑ " + (SystemService.networkAvailable
                            ? SystemService.upRateLabel : "—")
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textBody, false)
                        font.features: { "tnum": 1 }
                    }
                    Item { Layout.fillWidth: true }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 40

                    HistoryGraph {
                        id: networkHistoryGraph
                        objectName: "system-network-history"
                        anchors.fill: parent
                        values: SystemService.downHistory
                        secondValues: SystemService.upHistory
                        capacity: SystemService.historyLength
                        minimumScale: 1024
                        lineColor: Theme.surfaceText
                        secondColor: Qt.alpha(Theme.primary, 0.72)
                        fillOpacity: 0.14
                        lineWidth: 1.4
                        showHead: false
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: SystemService.downHistory.length < 2
                        text: SystemService.networkAvailable
                            ? "Measuring network traffic" : "Waiting for network samples"
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textCaption, false)
                    }
                }
            }
        }

        MetricPanel {
            id: devicePanel
            objectName: "system-device-panel"
            Layout.row: 1
            Layout.column: 1
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: 120
            Layout.preferredWidth: Math.max(1, (root.width - Theme.space2) / 2)
            Layout.preferredHeight: root.rowHeight

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space3
                spacing: Theme.space1

                Kicker {
                    Layout.fillWidth: true
                    text: "This device"
                }

                SystemInfoRow {
                    objectName: "system-device-gpu"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 18
                    label: "GPU"
                    value: SystemService.gpuModel
                    accent: Theme.primary
                }
                SystemInfoRow {
                    objectName: "system-device-display"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 18
                    label: "Display"
                    value: root.displayResolution
                    accent: Theme.tertiary
                }
                SystemInfoRow {
                    objectName: "system-device-os"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 18
                    label: "OS"
                    value: SystemService.osName
                    accent: Theme.secondary
                }
                SystemInfoRow {
                    objectName: "system-device-battery"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 18
                    label: "Battery"
                    value: root.batteryHealthLabel
                    accent: BatteryService.healthAvailable
                        ? Theme.warning : Theme.surfaceVariantText
                }
                SystemInfoRow {
                    objectName: "system-device-uptime"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 18
                    label: "Uptime"
                    value: SystemService.uptimeLabel
                    accent: Theme.warning
                }
            }
        }
    }

    component MetricPanel: Rectangle {
        radius: Theme.radiusMedium
        color: Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Theme.hairline
        clip: true
    }
}
