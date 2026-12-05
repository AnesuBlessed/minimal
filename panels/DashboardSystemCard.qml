import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// A glance, not a monitor: three rings (CPU, memory, disk), then one line
// of supporting facts. GPU and the full readout live on the System page.
DashboardCard {
    id: root

    signal pageRequested()

    accessibleName: "Open system overview"
    onActivated: root.pageRequested()

    readonly property var facts: {
        const parts = []
        if (SystemService.temperatureAvailable)
            parts.push(SystemService.temperatureInt + "°C")
        if (SystemService.uptimeLabel)
            parts.push("Up " + SystemService.uptimeLabel)
        return parts.join("  ·  ")
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space3 + 2
        spacing: Theme.space2

        DashboardLabel {
            Layout.fillWidth: true
            text: "System"
            trailing: "Details"
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.space2

            Gauge {
                label: "CPU"
                available: SystemService.cpuAvailable
                percent: SystemService.cpuPercent
                value: SystemService.cpuUsage
            }
            Gauge {
                label: "Memory"
                available: SystemService.memoryAvailable
                percent: SystemService.memoryPercent
                value: SystemService.memoryUsage
            }
            Gauge {
                label: "Disk"
                available: SystemService.storageAvailable
                percent: SystemService.diskPercent
                value: SystemService.diskUsage
            }
        }

        Text {
            Layout.fillWidth: true
            visible: root.facts.length > 0
            text: root.facts
            color: Theme.surfaceVariantText
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            font.features: { "tnum": 1 }
        }
    }

    component Gauge: ColumnLayout {
        id: gauge
        property string label: ""
        property bool available: true
        property int percent: 0
        property real value: 0
        readonly property bool high: available && percent >= 90
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        spacing: Theme.space1
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + (available ? percent + "%" : "Unavailable")

        RingGauge {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.maximumHeight: 76
            Layout.alignment: Qt.AlignHCenter
            value: gauge.available ? gauge.value : 0
            accent: gauge.high ? Theme.error : Theme.surfaceText

            Text {
                anchors.centerIn: parent
                text: gauge.available ? gauge.percent + "%" : "—"
                color: gauge.high ? Theme.error : Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                font.weight: Font.Medium
                font.features: { "tnum": 1 }
            }
        }
        Text {
            Layout.fillWidth: true
            text: gauge.label
            color: Theme.surfaceVariantText
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
    }
}
