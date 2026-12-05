import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// System detail, Quiet style: usage as four thin rings on the left,
// temperatures (small rings) and the machine's identity on the right.
// Only a reading at or above 90 turns red; everything else stays neutral.
Item {
    id: root

    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space2

        Panel {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.fillHeight: true
            title: "Usage"

            GridLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                columns: 2
                columnSpacing: Theme.space3
                rowSpacing: Theme.space4

                Dial {
                    label: "Processor"
                    available: SystemService.cpuAvailable
                    valueText: SystemService.cpuPercent + "%"
                    detail: SystemService.cpuAvailable ? "Current load" : "Waiting for samples"
                    level: SystemService.cpuUsage
                    high: SystemService.cpuPercent >= 90
                }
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
                    detail: SystemService.gpuUsageAvailable ? "Current load" : "No readable sensor"
                    level: SystemService.gpuUsage
                    high: SystemService.gpuPercent >= 90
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
                title: "Temperature"
                trailing: "0–100°C scale"

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space3

                    TempDial {
                        label: "Processor"
                        available: SystemService.temperatureAvailable
                        degrees: SystemService.temperature
                    }
                    TempDial {
                        label: "Graphics"
                        available: SystemService.gpuTemperatureAvailable
                        degrees: SystemService.gpuTemperature
                    }
                }
            }

            Panel {
                Layout.fillWidth: true
                Layout.fillHeight: true
                title: "This device"

                SystemInfoRow { Layout.fillWidth: true; label: "CPU"; value: SystemService.cpuModel }
                SystemInfoRow { Layout.fillWidth: true; label: "GPU"; value: SystemService.gpuModel }
                SystemInfoRow { Layout.fillWidth: true; label: "OS"; value: SystemService.osName }
                SystemInfoRow { Layout.fillWidth: true; label: "Uptime"; value: SystemService.uptimeLabel }
                Item { Layout.fillHeight: true }
            }
        }
    }

    component Panel: Rectangle {
        id: panel
        property string title: ""
        property string trailing: ""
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
                color: Qt.alpha(Theme.surfaceVariantText, 0.75)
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

    // A temperature on a 0–100 °C ring, with the label and reading beside it.
    component TempDial: RowLayout {
        id: temp
        property string label: ""
        property bool available: true
        property real degrees: 0
        readonly property bool alert: available && Math.round(degrees) >= 90
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        spacing: Theme.space2
        Accessible.role: Accessible.StaticText
        Accessible.name: label + " temperature: "
            + (available ? Math.round(degrees) + " degrees Celsius" : "Unavailable")

        RingGauge {
            Layout.preferredWidth: root.px(34)
            Layout.preferredHeight: root.px(34)
            thickness: 3
            value: temp.available ? temp.degrees / 100 : 0
            accent: temp.alert ? Theme.error : Theme.surfaceText
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0
            Text {
                Layout.fillWidth: true
                text: temp.label
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textCaption)
            }
            Text {
                text: temp.available ? Math.round(temp.degrees) + "°C" : "—"
                color: temp.alert ? Theme.error : Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textBody)
                font.weight: Font.Medium
                font.features: { "tnum": 1 }
            }
        }
    }
}
