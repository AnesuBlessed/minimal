import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import "../components"
import "../core"
import "../services"

// System detail, Quiet style. Left: live graphs for the processor and the
// network (the last two minutes, recorded in the background by
// SystemService). Right: memory, storage and graphics as usage rings, then
// the machine's identity. Rings warn from 75% and turn red at 90%.
Item {
    id: root

    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    readonly property bool cpuHot: SystemService.temperatureAvailable
        && SystemService.temperatureInt >= 90

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space2

        ColumnLayout {
            Layout.fillWidth: true
            Layout.preferredWidth: 1.15
            Layout.fillHeight: true
            spacing: Theme.space2

            Panel {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: 1
                title: "Processor"
                trailing: SystemService.temperatureAvailable
                    ? SystemService.temperatureInt + "°C" : ""
                trailingAlert: root.cpuHot

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2
                    Accessible.role: Accessible.StaticText
                    Accessible.name: "Processor load: " + (SystemService.cpuAvailable
                        ? SystemService.cpuPercent + " percent" : "waiting for samples")

                    BigReading {
                        text: SystemService.cpuAvailable ? SystemService.cpuPercent + "%" : "—"
                        alert: SystemService.cpuAvailable && SystemService.cpuPercent >= 90
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignBaseline
                        text: SystemService.cpuModel
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
                    }
                }
                HistoryGraph {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 28
                    capacity: SystemService.historyLength
                    values: SystemService.cpuHistory
                    maxValue: 1
                    lineColor: root.cpuHot || SystemService.cpuPercent >= 90
                        ? Theme.error : Theme.surfaceText

                    // The scale, on the guide lines (25, 50, 75%).
                    Repeater {
                        model: [75, 50, 25]
                        Text {
                            required property int modelData
                            anchors.right: parent.right
                            y: Math.round(parent.height * (1 - modelData / 100)) - height - 1
                            text: modelData + "%"
                            color: Qt.alpha(Theme.surfaceVariantText, 0.55)
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: root.px(Theme.textCaption - 2)
                            font.features: { "tnum": 1 }
                        }
                    }
                }
            }

            Panel {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: 1
                title: "Network"
                trailing: SystemService.networkInterface

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space4
                    Accessible.role: Accessible.StaticText
                    Accessible.name: SystemService.networkAvailable
                        ? "Download " + SystemService.downRateLabel
                            + ", upload " + SystemService.upRateLabel
                        : "Network: waiting for samples"

                    Rate {
                        arrow: "↓"
                        value: SystemService.networkAvailable ? SystemService.downRateLabel : "—"
                        tint: Theme.primary
                    }
                    Rate {
                        arrow: "↑"
                        value: SystemService.networkAvailable ? SystemService.upRateLabel : "—"
                        tint: Theme.surfaceVariantText
                    }
                    Item { Layout.fillWidth: true }
                }
                HistoryGraph {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 28
                    capacity: SystemService.historyLength
                    values: SystemService.downHistory
                    secondValues: SystemService.upHistory
                    maxValue: 0
                    minimumScale: 16384
                    lineColor: Theme.primary
                    secondColor: Qt.alpha(Theme.surfaceVariantText, 0.85)
                    showHead: false
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.fillHeight: true
            spacing: Theme.space2

            Panel {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: 1.7
                title: "Usage"

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: Theme.space3

                    UsageRing {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        label: "Memory"
                        icon: Icons.memory
                        figureSize: 24
                        available: SystemService.memoryAvailable
                        level: SystemService.memoryUsage
                        detail: SystemService.memoryAvailable ? SystemService.memoryLabel : "No readable data"
                    }
                    UsageRing {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        label: "Storage"
                        icon: Icons.hardDrive
                        figureSize: 24
                        available: SystemService.storageAvailable
                        level: SystemService.diskUsage
                        detail: SystemService.diskLabel
                    }
                    UsageRing {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        label: "Graphics"
                        icon: Icons.gpu
                        figureSize: 24
                        available: SystemService.gpuUsageAvailable
                        level: SystemService.gpuUsage
                        alert: SystemService.gpuTemperatureAvailable
                            && SystemService.gpuTemperatureInt >= 90
                        detail: SystemService.gpuTemperatureAvailable
                            ? SystemService.gpuTemperatureInt + "°C"
                            : SystemService.gpuUsageAvailable ? "Current load" : "No readable sensor"
                    }
                }
            }

            // Takes exactly the height its rows need, whatever the text
            // size; the usage rings above give up the difference.
            Panel {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                title: "This device"

                SystemInfoRow {
                    Layout.fillWidth: true
                    labelWidth: root.infoLabelWidth
                    label: "GPU"
                    value: SystemService.gpuModel
                }
                SystemInfoRow {
                    Layout.fillWidth: true
                    labelWidth: root.infoLabelWidth
                    label: "Display"
                    value: Math.round(Screen.width * Screen.devicePixelRatio) + " × "
                        + Math.round(Screen.height * Screen.devicePixelRatio)
                        + (Screen.devicePixelRatio !== 1 ? "  ·  " + Screen.devicePixelRatio + "×" : "")
                }
                SystemInfoRow {
                    Layout.fillWidth: true
                    labelWidth: root.infoLabelWidth
                    label: "OS"
                    value: SystemService.osName
                        + (SystemService.kernelRelease ? "  ·  " + SystemService.kernelRelease : "")
                }
                SystemInfoRow {
                    Layout.fillWidth: true
                    labelWidth: root.infoLabelWidth
                    visible: BatteryService.healthAvailable
                    label: "Battery"
                    value: BatteryService.healthPercentageInt + "% health  ·  " + BatteryService.healthLabel
                }
                SystemInfoRow {
                    Layout.fillWidth: true
                    labelWidth: root.infoLabelWidth
                    label: "Uptime"
                    value: SystemService.uptimeLabel
                }
            }
        }
    }

    // The headline number of a graph panel: a tall Bebas Neue figure.
    // Width of the widest "This device" label at the current text size.
    readonly property real infoLabelWidth: Math.ceil(Math.max(displayMetrics.advanceWidth,
        batteryMetrics.advanceWidth, uptimeMetrics.advanceWidth))
    TextMetrics {
        id: displayMetrics
        font.family: Config.appearance.fontFamily
        font.pixelSize: root.px(Theme.textCaption)
        text: "Display"
    }
    TextMetrics {
        id: batteryMetrics
        font: displayMetrics.font
        text: "Battery"
    }
    TextMetrics {
        id: uptimeMetrics
        font: displayMetrics.font
        text: "Uptime"
    }

    component BigReading: Text {
        property bool alert: false
        Layout.alignment: Qt.AlignBaseline
        color: alert ? Theme.error : Theme.surfaceText
        font.family: Typefaces.numeral
        font.pixelSize: root.px(38)
        font.letterSpacing: 0.5
    }

    // One direction of network throughput: a tinted arrow and the rate.
    component Rate: Row {
        property string arrow: ""
        property string value: ""
        property color tint: Theme.surfaceText
        spacing: 4
        Text {
            anchors.baseline: rateText.baseline
            text: parent.arrow
            color: parent.tint
            font.family: Config.appearance.fontFamily
            font.pixelSize: root.px(Theme.textBody)
            font.weight: Font.DemiBold
        }
        Text {
            id: rateText
            text: parent.value
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: root.px(Theme.textBody + 2)
            font.weight: Font.Medium
            font.features: { "tnum": 1 }
        }
    }

    component Panel: Rectangle {
        id: panel
        property string title: ""
        property string trailing: ""
        property bool trailingAlert: false
        default property alias content: body.data
        implicitHeight: body.implicitHeight + heading.implicitHeight + Theme.space3 * 2 + Theme.space2
        radius: Theme.radiusLarge
        color: Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Theme.hairline

        RowLayout {
            id: heading
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.space3
            Kicker {
                Layout.fillWidth: true
                text: panel.title
            }
            Text {
                visible: panel.trailing.length > 0
                text: panel.trailing
                color: panel.trailingAlert ? Theme.error : Qt.alpha(Theme.surfaceVariantText, 0.75)
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textCaption - 1)
            }
        }
        ColumnLayout {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: heading.bottom
            anchors.bottom: parent.bottom
            anchors.leftMargin: Theme.space3
            anchors.rightMargin: Theme.space3
            anchors.topMargin: Theme.space2
            anchors.bottomMargin: Theme.space3
            spacing: Theme.space2
        }
    }
}
