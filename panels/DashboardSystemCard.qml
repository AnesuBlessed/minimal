import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// A glance, not a monitor: CPU and memory, then one line of supporting
// facts. GPU and the full readout live on the System page.
DashboardCard {
    id: root

    signal pageRequested()

    accessibleName: "Open system overview"
    onActivated: root.pageRequested()

    readonly property var facts: {
        const parts = []
        if (SystemService.storageAvailable)
            parts.push("Disk " + SystemService.diskPercent + "%")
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

        Item { Layout.fillHeight: true }

        Meter {
            Layout.fillWidth: true
            label: "CPU"
            available: SystemService.cpuAvailable
            percent: SystemService.cpuPercent
            value: SystemService.cpuUsage
        }
        Meter {
            Layout.fillWidth: true
            Layout.topMargin: Theme.space1
            label: "Memory"
            available: SystemService.memoryAvailable
            percent: SystemService.memoryPercent
            value: SystemService.memoryUsage
        }

        Item { Layout.fillHeight: true }

        Text {
            Layout.fillWidth: true
            text: root.facts
            color: Theme.surfaceVariantText
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            font.features: { "tnum": 1 }
        }
    }

    component Meter: ColumnLayout {
        id: meter
        property string label: ""
        property bool available: true
        property int percent: 0
        property real value: 0
        readonly property bool high: available && percent >= 90
        spacing: 5

        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: meter.label
                color: Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
            }
            Text {
                text: meter.available ? meter.percent + "%" : "—"
                color: meter.high ? Theme.error : Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                font.weight: Font.Medium
                font.features: { "tnum": 1 }
            }
        }
        LevelTrack {
            Layout.fillWidth: true
            implicitHeight: 4
            value: meter.available ? meter.value : 0
            accent: meter.high ? Theme.error : Theme.surfaceText
        }
    }
}
