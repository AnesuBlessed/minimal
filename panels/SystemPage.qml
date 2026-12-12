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
        const refreshRate = Number(primaryDisplay?.refreshRate)
        if (!Number.isFinite(width) || width <= 0
                || !Number.isFinite(height) || height <= 0)
            return "Unavailable"
        return (primaryDisplay?.name ? String(primaryDisplay.name) + " · " : "")
            + Math.round(width) + " × " + Math.round(height)
            + (Number.isFinite(refreshRate) && refreshRate > 0
                ? " · " + Math.round(refreshRate * 100) / 100 + " Hz" : "")
    }
    readonly property string osLabel: SystemService.osName
        + (SystemService.kernelRelease.length > 0
            ? " · " + SystemService.kernelRelease : "")
    readonly property string batteryHealthLabel: {
        if (!BatteryService.available) {
            if (BatteryService.ups)
                return "UPS · " + Math.round(BatteryService.ups.percentage * 100) + "%"
            return "Not present"
        }
        if (BatteryService.healthAvailable)
            return BatteryService.healthPercentageInt + "% health · "
                + BatteryService.percentageInt + "% charge"
        return BatteryService.percentageInt + "% charge · health unavailable"
    }
    readonly property string networkStateLabel: {
        if (!NetworkService.available) return "Unavailable"
        if (NetworkService.captivePortal) return "Sign-in"
        if (NetworkService.limited) return "Limited"
        if (NetworkService.connected) return "Online"
        return NetworkService.wifiAvailable && !NetworkService.wifiEnabled
            ? "Wi-Fi off" : "Offline"
    }
    readonly property color networkStateColor: !NetworkService.available
        ? Theme.surfaceVariantText
        : NetworkService.captivePortal || NetworkService.limited
            ? Theme.warning
            : NetworkService.connected ? Theme.success : Theme.surfaceVariantText
    readonly property string networkName: NetworkService.wifiConnected
        ? NetworkService.ssid
        : NetworkService.ethernetConnected
            ? (NetworkService.connectionName === "Disconnected"
                ? "Ethernet" : NetworkService.connectionName)
            : !NetworkService.available ? "Network service unavailable"
            : NetworkService.connected ? "Active network"
            : NetworkService.wifiAvailable && !NetworkService.wifiEnabled
                ? "Wi-Fi disabled" : "No active connection"
    readonly property string networkDetail: NetworkService.wifiConnected
        ? (SystemService.networkInterface.length > 0
            ? SystemService.networkInterface + " · " : "")
                + NetworkService.signalPercent + "% signal"
        : NetworkService.ethernetConnected
            ? (SystemService.networkInterface || "Wired link")
            : NetworkService.connected ? NetworkService.detailLabel : ""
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
                        text: "Processor · last " + SystemService.historyWindowLabel
                    }
                    Text {
                        text: SystemService.temperatureAvailable
                            ? "CPU " + SystemService.temperatureInt + "°C" : "CPU temp —"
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
                        color: SystemService.cpuPercent >= 90 ? Theme.error
                            : SystemService.cpuPercent >= 75 ? Theme.warning
                            : Theme.surfaceText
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

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.radiusSmall
                        color: Theme.fillSubtle
                        border.width: 1
                        border.color: Theme.hairline
                    }
                    HistoryGraph {
                        id: cpuHistoryGraph
                        objectName: "system-cpu-history"
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space1
                        anchors.topMargin: Theme.space1
                        anchors.bottomMargin: Theme.space1
                        anchors.rightMargin: 31
                        values: SystemService.cpuHistory.length > 0
                            ? SystemService.cpuHistory
                            : SystemService.cpuAvailable ? [SystemService.cpuUsage] : []
                        capacity: SystemService.historyLength
                        maxValue: 1
                        lineColor: SystemService.cpuPercent >= 90 ? Theme.error
                            : SystemService.cpuPercent >= 75 ? Theme.warning
                            : Theme.tertiary
                        fillOpacity: 0.18
                        lineWidth: 1.5
                        showHead: true
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 3
                        anchors.top: parent.top
                        text: "100%"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(7, false)
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 3
                        anchors.verticalCenter: parent.verticalCenter
                        text: "50%"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(7, false)
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 3
                        anchors.bottom: parent.bottom
                        text: "0%"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(7, false)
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
                    Kicker { Layout.fillWidth: true; text: "Network" }
                    Rectangle {
                        Layout.preferredHeight: 18
                        Layout.minimumWidth: 50
                        implicitWidth: statePillContent.implicitWidth + Theme.space2
                        radius: height / 2
                        color: Qt.alpha(root.networkStateColor, 0.14)
                        border.width: 1
                        border.color: Qt.alpha(root.networkStateColor, 0.34)
                        RowLayout {
                            id: statePillContent
                            anchors.fill: parent
                            anchors.leftMargin: Theme.space1
                            anchors.rightMargin: Theme.space1
                            spacing: Theme.space1
                            Text {
                                text: NetworkService.icon
                                color: root.networkStateColor
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(9, true)
                            }
                            Text {
                                text: root.networkStateLabel
                                color: root.networkStateColor
                                font.family: Typefaces.headingSemiBold
                                font.pixelSize: Config.island.expandedPixelSize(8, false)
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: root.networkName
                        textFormat: Text.PlainText
                        color: Theme.surfaceText
                        elide: Text.ElideRight
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(10, false)
                        font.weight: Font.Medium
                    }
                    Text {
                        visible: root.networkDetail.length > 0
                        text: root.networkDetail
                        textFormat: Text.PlainText
                        color: Theme.surfaceVariantText
                        elide: Text.ElideLeft
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(8, false)
                        font.features: { "tnum": 1 }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space3
                    Text {
                        text: "↓ " + (SystemService.networkAvailable
                            ? SystemService.downRateLabel : "—")
                        color: Theme.primary
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textBody, false)
                        font.weight: Font.Medium
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        text: "↑ " + (SystemService.networkAvailable
                            ? SystemService.upRateLabel : "—")
                        color: Theme.secondary
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textBody, false)
                        font.weight: Font.Medium
                        font.features: { "tnum": 1 }
                    }
                    Item { Layout.fillWidth: true }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 28
                    spacing: Theme.space1
                    RowLayout {
                        Layout.fillWidth: true
                        Kicker { Layout.fillWidth: true; text: "Rate · B/s · last " + SystemService.historyWindowLabel }
                        RowLayout {
                            spacing: Theme.space2
                            Rectangle { width: 5; height: 5; radius: 2.5; color: Theme.primary }
                            Text {
                                text: "↓ Down"
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(7, false)
                            }
                            Rectangle { width: 5; height: 5; radius: 2.5; color: Theme.secondary }
                            Text {
                                text: "↑ Up"
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(7, false)
                            }
                        }
                    }
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 18
                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusSmall
                            color: Theme.fillSubtle
                            border.width: 1
                            border.color: Theme.hairline
                        }
                        HistoryGraph {
                            id: networkHistoryGraph
                            objectName: "system-network-history"
                            anchors.fill: parent
                            anchors.margins: Theme.space1
                            values: SystemService.downHistory.length > 0
                                ? SystemService.downHistory
                                : SystemService.networkAvailable ? [SystemService.networkDownRate] : []
                            secondValues: SystemService.upHistory.length > 0
                                ? SystemService.upHistory
                                : SystemService.networkAvailable ? [SystemService.networkUpRate] : []
                            capacity: SystemService.historyLength
                            minimumScale: 1024
                            lineColor: Theme.primary
                            secondColor: Theme.secondary
                            fillOpacity: 0.16
                            lineWidth: 1.3
                            showHead: false
                        }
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
                    value: root.osLabel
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
