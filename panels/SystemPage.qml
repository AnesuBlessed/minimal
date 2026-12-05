import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// System detail, Quiet style. Left: live graphs for the processor and the
// network (the last two minutes, recorded in the background by
// SystemService). Right: memory, storage and graphics as thin rings, then
// the machine's identity. Only a reading at or above 90 turns red.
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

                    Dial {
                        label: "Memory"
                        available: SystemService.memoryAvailable
                        valueText: SystemService.memoryPercent + "%"
                        detail: SystemService.memoryAvailable ? SystemService.memoryLabel : "No readable data"
                        level: SystemService.memoryUsage
                        high: SystemService.memoryPercent >= 90
                    }
                    Dial {
                        label: "Storage"
                        available: SystemService.storageAvailable
                        valueText: SystemService.diskPercent + "%"
                        detail: SystemService.diskLabel
                        level: SystemService.diskUsage
                        high: SystemService.diskPercent >= 90
                    }
                    Dial {
                        label: "Graphics"
                        available: SystemService.gpuUsageAvailable
                        valueText: SystemService.gpuPercent + "%"
                        detail: SystemService.gpuTemperatureAvailable
                            ? SystemService.gpuTemperatureInt + "°C"
                            : SystemService.gpuUsageAvailable ? "Current load" : "No readable sensor"
                        level: SystemService.gpuUsage
                        high: SystemService.gpuPercent >= 90
                            || (SystemService.gpuTemperatureAvailable
                                && SystemService.gpuTemperatureInt >= 90)
                    }
                }
            }

            Panel {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: 1
                title: "This device"

                SystemInfoRow { Layout.fillWidth: true; label: "GPU"; value: SystemService.gpuModel }
                SystemInfoRow { Layout.fillWidth: true; label: "OS"; value: SystemService.osName }
                SystemInfoRow { Layout.fillWidth: true; label: "Uptime"; value: SystemService.uptimeLabel }
                Item { Layout.fillHeight: true }
            }
        }
    }

    // The headline number of a graph panel: large, light, tabular.
    component BigReading: Text {
        property bool alert: false
        Layout.alignment: Qt.AlignBaseline
        color: alert ? Theme.error : Theme.surfaceText
        font.family: Config.appearance.fontFamily
        font.pixelSize: root.px(30)
        font.weight: Font.Light
        font.features: { "tnum": 1 }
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
            Text {
                Layout.fillWidth: true
                text: panel.title
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textCaption)
                font.weight: Font.Medium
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

    // A usage reading: ring with the percentage inside, label and detail below.
    component Dial: ColumnLayout {
        id: dial
        property string label: ""
        property string valueText: ""
        property string detail: ""
        property bool available: true
        property real level: 0
        property bool high: false
        readonly property bool alert: available && high
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        Layout.preferredHeight: 1
        spacing: 2
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + (available ? valueText : "Unavailable")
            + (detail ? ", " + detail : "")

        RingGauge {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.maximumHeight: 76
            Layout.minimumHeight: 40
            Layout.bottomMargin: Theme.space1
            value: dial.available ? dial.level : 0
            accent: dial.alert ? Theme.error : Theme.surfaceText

            Text {
                anchors.centerIn: parent
                text: dial.available ? dial.valueText : "—"
                color: dial.alert ? Theme.error : Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textBody)
                font.weight: Font.Medium
                font.features: { "tnum": 1 }
            }
        }
        Text {
            Layout.fillWidth: true
            text: dial.label
            color: Theme.surfaceText
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: root.px(Theme.textSmall)
        }
        Text {
            Layout.fillWidth: true
            visible: dial.detail.length > 0
            text: dial.detail
            color: Qt.alpha(Theme.surfaceVariantText, 0.8)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: root.px(Theme.textCaption)
            font.features: { "tnum": 1 }
        }
    }
}
