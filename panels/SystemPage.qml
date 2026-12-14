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
    readonly property color cpuTone: SystemService.cpuPercent >= 90 ? Theme.error
        : SystemService.cpuPercent >= 75 ? Theme.warning : Theme.tertiary
    readonly property color cpuTemperatureTone: !SystemService.temperatureAvailable
        ? Theme.surfaceVariantText
        : SystemService.temperatureInt >= 85 ? Theme.error
        : SystemService.temperatureInt >= 75 ? Theme.warning
        : Theme.surfaceVariantText
    readonly property string cpuStateLabel: !SystemService.cpuAvailable ? "No data"
        : SystemService.cpuPercent >= 90 ? "Heavy"
        : SystemService.cpuPercent >= 75 ? "Busy" : "Nominal"
    readonly property int cpuAveragePercent: averagePercent(SystemService.cpuHistory)
    readonly property int cpuPeakPercent: peakPercent(SystemService.cpuHistory)
    readonly property real rowHeight: Math.max(1,
        (height - Theme.space2) / 2)

    function averagePercent(values): int {
        const list = values || []
        if (list.length === 0)
            return 0
        let total = 0
        for (const value of list)
            total += Number(value) || 0
        return Math.round(total / list.length * 100)
    }

    function peakPercent(values): int {
        let peak = 0
        for (const value of values || [])
            peak = Math.max(peak, Number(value) || 0)
        return Math.round(peak * 100)
    }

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
                spacing: Theme.space2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    Kicker {
                        Layout.fillWidth: true
                        text: "Processor"
                    }
                    Text {
                        text: root.cpuStateLabel
                        color: root.cpuTone
                        font.family: Typefaces.headingSemiBold
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.textMicro, false)
                        font.weight: Font.DemiBold
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 0.8
                    }
                    Rectangle {
                        Layout.preferredHeight: 19
                        implicitWidth: temperatureRow.implicitWidth + Theme.space3
                        radius: height / 2
                        color: Qt.alpha(root.cpuTemperatureTone, 0.10)
                        border.width: 1
                        border.color: Qt.alpha(root.cpuTemperatureTone, 0.22)

                        RowLayout {
                            id: temperatureRow
                            anchors.centerIn: parent
                            spacing: Theme.space1
                            Text {
                                text: Icons.thermometer
                                color: root.cpuTemperatureTone
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(9, true)
                            }
                            Text {
                                text: SystemService.temperatureAvailable
                                    ? SystemService.temperatureInt + "°C" : "—"
                                color: root.cpuTemperatureTone
                                font.family: Typefaces.numeral
                                font.pixelSize: Config.island.expandedPixelSize(10, false)
                                font.features: { "tnum": 1 }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Config.island.expandedPixelSize(38, false)
                    spacing: Theme.space2

                    Item {
                        implicitWidth: cpuValue.implicitWidth
                            + cpuUnit.implicitWidth + 1
                        implicitHeight: cpuValue.implicitHeight

                        Text {
                            id: cpuValue
                            objectName: "system-cpu-now"
                            text: SystemService.cpuAvailable
                                ? SystemService.cpuPercent : "—"
                            color: root.cpuTone
                            font.family: Typefaces.numeral
                            font.pixelSize: Config.island.expandedPixelSize(34, false)
                            font.features: { "tnum": 1 }
                        }
                        Text {
                            id: cpuUnit
                            anchors.left: cpuValue.right
                            anchors.baseline: cpuValue.baseline
                            visible: SystemService.cpuAvailable
                            text: "%"
                            color: Qt.alpha(root.cpuTone, 0.7)
                            font.family: Typefaces.softMedium
                            font.weight: Font.Medium
                            font.pixelSize: Config.island.expandedPixelSize(12, false)
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Text {
                            Layout.fillWidth: true
                            text: "Current load"
                            color: Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(
                                Theme.textMicro, false)
                        }
                        Text {
                            Layout.fillWidth: true
                            text: SystemService.cpuModel
                            color: Theme.surfaceText
                            elide: Text.ElideRight
                            font.family: Typefaces.softMedium
                            font.weight: Font.Medium
                            font.pixelSize: Config.island.expandedPixelSize(10, false)
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 40

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.radiusSmall
                        color: Qt.alpha(Theme.surfaceContainer, 0.34)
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
                        lineColor: root.cpuTone
                        fillOpacity: 0.22
                        lineWidth: 1.6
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

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2
                    Text {
                        Layout.fillWidth: true
                        text: "Avg " + root.cpuAveragePercent + "%  ·  Peak "
                            + root.cpuPeakPercent + "%  ·  last "
                            + SystemService.historyWindowLabel
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.numeral
                        font.pixelSize: Config.island.expandedPixelSize(8, false)
                        font.features: { "tnum": 1 }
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
                spacing: Theme.space2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    Rectangle {
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        Layout.alignment: Qt.AlignTop
                        radius: 7
                        color: Qt.alpha(root.networkStateColor, 0.12)
                        border.width: 1
                        border.color: Qt.alpha(root.networkStateColor, 0.24)
                        Text {
                            anchors.centerIn: parent
                            text: NetworkService.icon
                            color: root.networkStateColor
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(12, true)
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.space2
                            Kicker {
                                Layout.fillWidth: true
                                text: "Network"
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
                        Text {
                            Layout.fillWidth: true
                            text: root.networkName
                            textFormat: Text.PlainText
                            color: Theme.surfaceText
                            elide: Text.ElideRight
                            font.family: Typefaces.softMedium
                            font.pixelSize: Config.island.expandedPixelSize(13, false)
                            font.weight: Font.Medium
                        }
                    }
                    Rectangle {
                        Layout.preferredHeight: 20
                        Layout.alignment: Qt.AlignTop
                        Layout.minimumWidth: 50
                        implicitWidth: statePillContent.implicitWidth + Theme.space2
                        radius: height / 2
                        color: Qt.alpha(root.networkStateColor, 0.12)
                        border.width: 1
                        border.color: Qt.alpha(root.networkStateColor, 0.30)
                        RowLayout {
                            id: statePillContent
                            anchors.fill: parent
                            anchors.leftMargin: Theme.space1
                            anchors.rightMargin: Theme.space1
                            spacing: Theme.space1
                            Rectangle {
                                width: 5
                                height: 5
                                radius: 2.5
                                color: root.networkStateColor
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
                    spacing: Theme.space2

                    RateTile {
                        Layout.fillWidth: true
                        label: "Download"
                        value: SystemService.networkAvailable
                            ? SystemService.downRateLabel : "—"
                        tone: Theme.primary
                        arrow: "↓"
                    }
                    RateTile {
                        Layout.fillWidth: true
                        label: "Upload"
                        value: SystemService.networkAvailable
                            ? SystemService.upRateLabel : "—"
                        tone: Theme.secondary
                        arrow: "↑"
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 36
                    spacing: 2
                    RowLayout {
                        Layout.fillWidth: true
                        Kicker {
                            Layout.fillWidth: true
                            text: "Throughput · B/s · last "
                                + SystemService.historyWindowLabel
                        }
                        RowLayout {
                            spacing: Theme.space2
                            Rectangle { width: 5; height: 5; radius: 2.5; color: Theme.primary }
                            Text {
                                text: "Down"
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(7, false)
                            }
                            Rectangle { width: 5; height: 5; radius: 2.5; color: Theme.secondary }
                            Text {
                                text: "Up"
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
                            color: Qt.alpha(Theme.surfaceContainer, 0.34)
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
                            fillOpacity: 0.18
                            lineWidth: 1.4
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

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    Kicker {
                        Layout.fillWidth: true
                        text: "This device"
                    }
                    Rectangle {
                        Layout.preferredHeight: 20
                        implicitWidth: uptimeRow.implicitWidth + Theme.space3
                        radius: height / 2
                        color: Theme.fillSubtle
                        border.width: 1
                        border.color: Theme.hairline

                        RowLayout {
                            id: uptimeRow
                            anchors.centerIn: parent
                            spacing: Theme.space1
                            Text {
                                text: Icons.clock
                                color: Theme.surfaceVariantText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(9, true)
                            }
                            Text {
                                text: "Up " + SystemService.uptimeLabel
                                color: Theme.surfaceVariantText
                                font.family: Typefaces.numeral
                                font.pixelSize: Config.island.expandedPixelSize(8, false)
                                font.features: { "tnum": 1 }
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.hairline
                }

                SystemInfoRow {
                    objectName: "system-device-gpu"
                    Layout.fillWidth: true
                    icon: Icons.gpu
                    label: "GPU"
                    value: SystemService.gpuModel
                    accent: Theme.primary
                }
                SystemInfoRow {
                    objectName: "system-device-display"
                    Layout.fillWidth: true
                    icon: Icons.monitor
                    label: "Display"
                    value: root.displayResolution
                    accent: Theme.tertiary
                }
                SystemInfoRow {
                    objectName: "system-device-os"
                    Layout.fillWidth: true
                    icon: Icons.layers
                    label: "OS"
                    value: root.osLabel
                    accent: Theme.secondary
                }
                SystemInfoRow {
                    objectName: "system-device-battery"
                    Layout.fillWidth: true
                    icon: BatteryService.available
                        ? BatteryService.icon : Icons.plugZap
                    label: "Battery"
                    value: root.batteryHealthLabel
                    accent: BatteryService.healthAvailable
                        ? Theme.warning : Theme.surfaceVariantText
                }
                Item { Layout.fillHeight: true }
            }
        }
    }

    component RateTile: Rectangle {
        id: rate
        property string label: ""
        property string value: "—"
        property color tone: Theme.primary
        property string arrow: "↓"
        implicitHeight: 36
        radius: Theme.radiusSmall
        color: Qt.alpha(rate.tone, 0.07)
        border.width: 1
        border.color: Qt.alpha(rate.tone, 0.16)

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.space2
            anchors.rightMargin: Theme.space2
            spacing: Theme.space1

            Text {
                text: rate.arrow
                color: rate.tone
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(12, false)
                font.weight: Font.DemiBold
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                    Layout.fillWidth: true
                    text: rate.label
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Typefaces.headingSemiBold
                    font.pixelSize: Config.island.expandedPixelSize(7, false)
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 0.7
                }
                Text {
                    Layout.fillWidth: true
                    text: rate.value
                    color: Theme.surfaceText
                    elide: Text.ElideRight
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(12, false)
                    font.features: { "tnum": 1 }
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
