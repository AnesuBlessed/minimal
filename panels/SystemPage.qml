import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// System detail, Quiet style: plain labelled meters instead of six dials.
// Usage on the left, temperatures and the machine's identity on the right.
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

            Meter {
                label: "Processor"
                available: SystemService.cpuAvailable
                valueText: SystemService.cpuPercent + "%"
                detail: SystemService.cpuAvailable ? "Current load" : "Waiting for CPU samples"
                level: SystemService.cpuUsage
                high: SystemService.cpuPercent >= 90
            }
            Meter {
                label: "Memory"
                available: SystemService.memoryAvailable
                valueText: SystemService.memoryPercent + "%"
                detail: SystemService.memoryAvailable ? SystemService.memoryLabel
                    : "No readable memory data"
                level: SystemService.memoryUsage
                high: SystemService.memoryPercent >= 90
            }
            Meter {
                label: "Storage"
                available: SystemService.storageAvailable
                valueText: SystemService.diskPercent + "%"
                detail: SystemService.diskLabel
                level: SystemService.diskUsage
                high: SystemService.diskPercent >= 90
            }
            Meter {
                label: "Graphics"
                available: SystemService.gpuUsageAvailable
                valueText: SystemService.gpuPercent + "%"
                detail: SystemService.gpuUsageAvailable ? "Current load"
                    : "No readable load sensor"
                level: SystemService.gpuUsage
                high: SystemService.gpuPercent >= 90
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

                Meter {
                    label: "Processor"
                    available: SystemService.temperatureAvailable
                    valueText: SystemService.temperatureInt + "°C"
                    level: SystemService.temperatureAvailable
                        ? Math.max(0, Math.min(1, SystemService.temperature / 100)) : 0
                    high: SystemService.temperatureInt >= 90
                }
                Meter {
                    label: "Graphics"
                    available: SystemService.gpuTemperatureAvailable
                    valueText: SystemService.gpuTemperatureInt + "°C"
                    level: SystemService.gpuTemperatureAvailable
                        ? Math.max(0, Math.min(1, SystemService.gpuTemperature / 100)) : 0
                    high: SystemService.gpuTemperatureInt >= 90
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

    component Meter: ColumnLayout {
        id: meter
        property string label: ""
        property string valueText: ""
        property string detail: ""
        property bool available: true
        property real level: 0
        property bool high: false
        readonly property bool alert: available && high
        Layout.fillWidth: true
        spacing: 4
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + (available ? valueText : "Unavailable")
            + (detail ? ", " + detail : "")

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space2
            Text {
                text: meter.label
                color: Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textSmall)
            }
            Text {
                Layout.fillWidth: true
                visible: meter.detail.length > 0
                text: meter.detail
                color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textCaption)
            }
            Item { Layout.fillWidth: true; visible: meter.detail.length === 0 }
            Text {
                text: meter.available ? meter.valueText : "—"
                color: meter.alert ? Theme.error : Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textSmall)
                font.weight: Font.Medium
                font.features: { "tnum": 1 }
            }
        }
        LevelTrack {
            Layout.fillWidth: true
            implicitHeight: 4
            value: meter.available && Number.isFinite(meter.level)
                ? Math.max(0, Math.min(1, meter.level)) : 0
            accent: meter.alert ? Theme.error : Theme.surfaceText
        }
    }
}
