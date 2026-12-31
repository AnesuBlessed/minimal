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
    readonly property color cpuTone: SystemService.cpuPercent >= 90 ? Theme.error
        : SystemService.cpuPercent >= 75 ? Theme.warning : Theme.primary
    readonly property string networkDetail: NetworkService.ethernetConnected
        ? (SystemService.networkInterface || "Wired")
        : NetworkService.wifiConnected ? NetworkService.signalPercent + "% signal" : ""
    readonly property var cpuSamples: SystemService.cpuHistory.length > 0
        ? SystemService.cpuHistory : SystemService.cpuAvailable ? [SystemService.cpuUsage] : []
    readonly property string cpuSummary: {
        if (cpuSamples.length === 0)
            return ""
        let total = 0
        let peak = 0
        for (const sample of cpuSamples) {
            total += sample
            peak = Math.max(peak, sample)
        }
        return "Avg " + Math.round(total * 100 / cpuSamples.length)
            + "% · Peak " + Math.round(peak * 100) + "%"
    }

    Flickable {
        id: scroller
        anchors.fill: parent
        contentWidth: width
        contentHeight: cards.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        WheelScrollHandler { scrollArea: scroller }

        GridLayout {
            id: cards
            width: scroller.width
            height: Math.max(scroller.height, implicitHeight)
            columns: width >= 560 ? 2 : 1
            columnSpacing: Theme.space2
            rowSpacing: Theme.space2

            MetricPanel {
                objectName: "system-processor-panel"
                PanelTitle {
                    Layout.fillWidth: true
                    text: "Processor"
                    trailing: SystemService.temperatureAvailable
                        ? SystemService.temperatureInt + " °C" : ""
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2
                    ValueText {
                        text: SystemService.cpuAvailable ? SystemService.cpuPercent + "%" : "—"
                        font.family: Typefaces.numeral
                        font.weight: Font.Normal
                        font.pixelSize: Config.island.expandedPixelSize(26, false)
                        color: root.cpuTone
                    }
                    DetailText {
                        Layout.fillWidth: true
                        text: SystemService.cpuModel
                    }
                }

                HistoryGraph {
                    objectName: "system-cpu-history"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 54
                    Layout.preferredHeight: 60
                    values: root.cpuSamples
                    capacity: SystemService.historyLength
                    lineColor: root.cpuTone
                    lineWidth: 2
                }

                RowLayout {
                    Layout.fillWidth: true
                    DetailText {
                        Layout.fillWidth: true
                        text: "0–100% · Last " + SystemService.historyWindowLabel
                    }
                    DetailText {
                        visible: text.length > 0
                        text: root.cpuSummary
                    }
                }
            }

            MetricPanel {
                objectName: "system-usage-panel"
                PanelTitle {
                    Layout.fillWidth: true
                    text: "Usage"
                }
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    uniformCellSizes: true
                    spacing: Theme.space2

                    UsageRing {
                        objectName: "system-usage-cpu"
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignTop
                        label: "CPU"
                        icon: Icons.cpu
                        traceColor: Theme.primary
                        level: SystemService.cpuUsage
                        available: SystemService.cpuAvailable
                        maximumRingSize: 78
                    }
                    UsageRing {
                        objectName: "system-usage-memory"
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignTop
                        label: "Memory"
                        icon: Icons.memory
                        traceColor: Theme.water
                        level: SystemService.memoryUsage
                        available: SystemService.memoryAvailable
                        detail: available ? SystemService.memoryLabel : "No data"
                        maximumRingSize: 78
                    }
                    UsageRing {
                        objectName: "system-usage-storage"
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignTop
                        label: "Storage"
                        icon: Icons.hardDrive
                        traceColor: Theme.mint
                        level: SystemService.diskUsage
                        available: SystemService.storageAvailable
                        detail: available ? SystemService.diskLabel : "No data"
                        maximumRingSize: 78
                    }
                }
            }

            MetricPanel {
                objectName: "system-network-panel"
                PanelTitle {
                    Layout.fillWidth: true
                    icon: NetworkService.icon
                    text: "Network"
                    trailing: "Last " + SystemService.historyWindowLabel
                }

                RowLayout {
                    Layout.fillWidth: true
                    DetailText {
                        Layout.fillWidth: true
                        text: NetworkService.statusLabel
                        color: Theme.surfaceText
                    }
                    DetailText {
                        visible: text.length > 0
                        text: root.networkDetail
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space3
                    RateReading {
                        Layout.fillWidth: true
                        label: "↓ Download"
                        value: SystemService.networkAvailable ? SystemService.downRateLabel : "—"
                        tone: Theme.water
                    }
                    RateReading {
                        Layout.fillWidth: true
                        label: "↑ Upload"
                        value: SystemService.networkAvailable ? SystemService.upRateLabel : "—"
                        tone: Theme.mint
                    }
                }

                HistoryGraph {
                    objectName: "system-network-history"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 56
                    Layout.preferredHeight: 66
                    values: SystemService.downHistory.length > 0 ? SystemService.downHistory
                        : SystemService.networkAvailable ? [SystemService.networkDownRate] : []
                    secondValues: SystemService.upHistory.length > 0 ? SystemService.upHistory
                        : SystemService.networkAvailable ? [SystemService.networkUpRate] : []
                    capacity: SystemService.historyLength
                    maxValue: 0
                    minimumScale: 1024
                    lineColor: Theme.water
                    secondColor: Theme.mint
                    secondDashed: true
                    lineWidth: 2
                    showHead: false
                }
            }

            MetricPanel {
                objectName: "system-device-panel"
                PanelTitle {
                    Layout.fillWidth: true
                    text: "This device"
                    trailing: "Up " + SystemService.uptimeLabel
                }
                SystemInfoRow {
                    objectName: "system-device-gpu"
                    Layout.fillWidth: true
                    icon: Icons.gpu
                    label: "GPU"
                    value: SystemService.gpuModel
                }
                SystemInfoRow {
                    objectName: "system-device-display"
                    Layout.fillWidth: true
                    icon: Icons.monitor
                    label: "Display"
                    value: root.displayResolution
                }
                SystemInfoRow {
                    objectName: "system-device-os"
                    Layout.fillWidth: true
                    icon: Icons.layers
                    label: "OS"
                    value: root.osLabel
                }
                SystemInfoRow {
                    objectName: "system-device-battery"
                    Layout.fillWidth: true
                    icon: BatteryService.available ? BatteryService.icon : Icons.plugZap
                    label: "Battery"
                    value: root.batteryHealthLabel
                }
                Item { Layout.fillHeight: true }
            }
        }
    }

    component MetricPanel: Rectangle {
        default property alias content: body.data
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        Layout.minimumWidth: 0
        Layout.minimumHeight: implicitHeight
        implicitHeight: body.implicitHeight + Theme.space3 * 2
        radius: Theme.radiusMedium
        color: Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Theme.hairline

        ColumnLayout {
            id: body
            anchors.fill: parent
            anchors.margins: Theme.space3
            spacing: Theme.space1
        }
    }

    component PanelTitle: RowLayout {
        id: heading
        property alias text: title.text
        property string trailing: ""
        property string icon: ""
        spacing: Theme.space2

        Text {
            visible: heading.icon.length > 0
            text: heading.icon
            color: Theme.primary
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(15, true)
        }
        ValueText {
            id: title
            font.family: Typefaces.headingSemiBold
            Layout.fillWidth: true
            font.pixelSize: Config.island.expandedPixelSize(15, false)
        }
        DetailText {
            visible: text.length > 0
            text: heading.trailing
        }
    }

    component ValueText: DetailText {
        color: Theme.surfaceText
        font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
    }

    component DetailText: Text {
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.surfaceVariantText
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(11, false)
        // Every reading on an instrument panel is tabular: numbers that
        // change in place must not make the line breathe around them.
        font.features: { "tnum": 1 }
    }

    component RateReading: ColumnLayout {
        id: rate
        property string label
        property string value
        property color tone
        spacing: 2

        DetailText {
            Layout.fillWidth: true
            text: rate.label
            color: rate.tone
        }
        ValueText {
            Layout.fillWidth: true
            text: rate.value
            font.pixelSize: Config.island.expandedPixelSize(14, false)
        }
    }
}
