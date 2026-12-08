import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// A glance, not a monitor: three usage rings (CPU, memory, disk), each with
// one supporting fact, then the last minute of CPU as a small line beside
// the uptime. GPU and the full readout live on the System page.
DashboardCard {
    id: root

    signal pageRequested()

    accessibleName: "Open system overview"
    onActivated: root.pageRequested()

    // Short enough for the ring's column: "27 GB free", "4.2 GB free".
    readonly property string freeDisk: SystemService.storageAvailable
        && SystemService.diskTotalBytes > 0
        ? compactBytes(Math.max(0, SystemService.diskTotalBytes
            - SystemService.diskUsedBytes)) + " free" : ""

    function compactBytes(bytes: real): string {
        const gib = bytes / 1073741824
        if (gib >= 1000)
            return (gib / 1024).toFixed(gib >= 10240 ? 0 : 1) + " TB"
        if (gib >= 10)
            return Math.round(gib) + " GB"
        if (gib >= 1)
            return gib.toFixed(1) + " GB"
        return Math.round(bytes / 1048576) + " MB"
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

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space2

            HistoryGraph {
                objectName: "dashboard-cpu-history"
                Layout.fillWidth: true
                Layout.preferredHeight: 26
                visible: SystemService.cpuAvailable
                values: SystemService.cpuHistory
                capacity: SystemService.historyLength
                maxValue: 1
                guideColor: "transparent"
                lineColor: Theme.surfaceVariantText
                fillOpacity: 0.18
                lineWidth: 1.25
            }
            Text {
                Layout.alignment: Qt.AlignVCenter
                visible: SystemService.uptimeLabel.length > 0
                text: "Up " + SystemService.uptimeLabel
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                font.features: { "tnum": 1 }
            }
        }
    }
}
