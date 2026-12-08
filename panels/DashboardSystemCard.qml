import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// A glance, not a monitor: three usage rings (CPU, memory, disk), each with
// one supporting fact, then the uptime. GPU and the full readout live on
// the System page.
DashboardCard {
    id: root

    signal pageRequested()

    accessibleName: "Open system overview"
    onActivated: root.pageRequested()

    readonly property string freeDisk: SystemService.storageAvailable
        && SystemService.diskTotalBytes > 0
        ? SystemService.formatBytes(Math.max(0, SystemService.diskTotalBytes
            - SystemService.diskUsedBytes)) + " free" : ""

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

            UsageRing {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                maximumRingSize: 76
                minimumRingSize: 36
                label: "CPU"
                icon: Icons.cpu
                available: SystemService.cpuAvailable
                level: SystemService.cpuUsage
                detail: SystemService.temperatureAvailable
                    ? SystemService.temperatureInt + "°C" : ""
            }
            UsageRing {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                maximumRingSize: 76
                minimumRingSize: 36
                label: "Memory"
                icon: Icons.memory
                available: SystemService.memoryAvailable
                level: SystemService.memoryUsage
                detail: SystemService.memoryAvailable
                    ? SystemService.formatBytes(SystemService.memoryUsedBytes) : ""
            }
            UsageRing {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                maximumRingSize: 76
                minimumRingSize: 36
                label: "Disk"
                icon: Icons.hardDrive
                available: SystemService.storageAvailable
                level: SystemService.diskUsage
                detail: root.freeDisk
            }
        }

        Text {
            Layout.fillWidth: true
            visible: SystemService.uptimeLabel.length > 0
            text: "Up " + SystemService.uptimeLabel
            color: Theme.surfaceVariantText
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            font.features: { "tnum": 1 }
        }
    }
}
