import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

Item {
    id: root
    signal personalImageRequested()

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space3

        ColumnLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            spacing: 0

            Text {
                text: "System overview"
                color: Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textTitle, false)
                font.weight: Font.DemiBold
            }
            Text {
                text: "Live system health · temperature scale 0–100°C"
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(9, false)
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: 3
            rows: 2
            columnSpacing: Theme.space3
            rowSpacing: Theme.space3

            SystemGauge {
                Layout.fillWidth: true
                Layout.fillHeight: true
                label: "Processor"
                value: SystemService.cpuAvailable
                    ? SystemService.cpuPercent + "%" : "Unavailable"
                detail: SystemService.cpuAvailable
                    ? "Current CPU load" : "Waiting for CPU samples"
                icon: "󰘚"
                level: SystemService.cpuUsage
                accent: SystemService.cpuPercent >= 90
                    ? Theme.error : Theme.primary
            }

            SystemGauge {
                Layout.fillWidth: true
                Layout.fillHeight: true
                label: "Memory"
                value: SystemService.memoryAvailable
                    ? SystemService.memoryPercent + "%" : "Unavailable"
                detail: SystemService.memoryAvailable
                    ? SystemService.memoryLabel : "No readable memory data"
                icon: "󰍛"
                level: SystemService.memoryUsage
                accent: SystemService.memoryPercent >= 90
                    ? Theme.error : Theme.tertiary
            }

            SystemGauge {
                Layout.fillWidth: true
                Layout.fillHeight: true
                label: "Storage used"
                value: SystemService.storageAvailable
                    ? SystemService.diskPercent + "%" : "Unavailable"
                detail: SystemService.diskLabel
                icon: "󰋊"
                level: SystemService.diskUsage
                accent: SystemService.diskPercent >= 90
                    ? Theme.error : Theme.secondary
            }

            SystemGauge {
                Layout.fillWidth: true
                Layout.fillHeight: true
                label: "CPU temperature"
                value: SystemService.temperatureAvailable
                    ? SystemService.temperatureInt + "°C" : "Unavailable"
                detail: SystemService.temperatureAvailable
                    ? "CPU sensor · 0–100°C scale" : "No readable sensor"
                icon: "󰔏"
                level: SystemService.temperatureAvailable
                    ? Math.max(0, Math.min(1,
                        SystemService.temperature / 100)) : 0
                accent: SystemService.temperatureInt >= 90
                    ? Theme.error : Theme.warning
            }

            SystemGauge {
                Layout.fillWidth: true
                Layout.fillHeight: true
                label: "GPU load"
                value: SystemService.gpuUsageAvailable
                    ? SystemService.gpuPercent + "%" : "Unavailable"
                detail: SystemService.gpuUsageAvailable
                    ? "Current graphics load" : "No readable load sensor"
                icon: "󰢮"
                level: SystemService.gpuUsage
                accent: SystemService.gpuPercent >= 90
                    ? Theme.error : Theme.secondary
            }

            SystemGauge {
                Layout.fillWidth: true
                Layout.fillHeight: true
                label: "GPU temperature"
                value: SystemService.gpuTemperatureAvailable
                    ? SystemService.gpuTemperatureInt + "°C" : "Unavailable"
                detail: SystemService.gpuTemperatureAvailable
                    ? "GPU sensor · 0–100°C scale" : "No readable sensor"
                icon: "󰔏"
                level: SystemService.gpuTemperatureAvailable
                    ? Math.max(0, Math.min(1,
                        SystemService.gpuTemperature / 100)) : 0
                accent: SystemService.gpuTemperatureInt >= 90
                    ? Theme.error : Theme.tertiary
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 98
            radius: Theme.radiusMedium
            color: Qt.alpha(Theme.surfaceContainerHigh, 0.52)
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Qt.alpha(Theme.outlineVariant, 0.34)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.space3
                anchors.rightMargin: Theme.space4
                spacing: Theme.space3

                PersonalLogo {
                    Layout.preferredWidth: 190
                    Layout.fillHeight: true
                    imageMargin: Theme.space2
                    onEditRequested: root.personalImageRequested()
                }

                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 72
                    color: Qt.alpha(Theme.outlineVariant, 0.46)
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    SystemInfoRow {
                        Layout.fillWidth: true
                        label: "CPU"
                        value: SystemService.cpuModel
                        accent: Theme.primary
                    }
                    SystemInfoRow {
                        Layout.fillWidth: true
                        label: "GPU"
                        value: SystemService.gpuModel
                        accent: Theme.tertiary
                    }
                    SystemInfoRow {
                        Layout.fillWidth: true
                        label: "OS"
                        value: SystemService.osName
                        accent: Theme.secondary
                    }
                    SystemInfoRow {
                        Layout.fillWidth: true
                        label: "UPTIME"
                        value: SystemService.uptimeLabel
                        accent: Theme.warning
                    }
                }
            }
        }
    }

    // Kept local to the System page so the Battery page keeps its own layout.
    // The arc is a bounded fraction of the live value, not a fabricated graph.
    component SystemGauge: Rectangle {
        id: gauge
        property string label: ""
        property string value: "Unavailable"
        property string detail: ""
        property string icon: ""
        property real level: 0
        property color accent: Theme.primary
        readonly property real fraction: Number.isFinite(level)
            ? Math.max(0, Math.min(1, level)) : 0
        readonly property bool unavailable: value === "Unavailable"
        radius: Theme.radiusLarge
        color: Qt.alpha(Theme.surfaceContainerHigh, 0.56)
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Qt.alpha(Theme.outlineVariant, 0.36)
        clip: true
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + value + ", " + detail

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Theme.space1
            spacing: 1
            Item { Layout.fillHeight: true }
            Item {
                id: dial
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: Math.max(32, Math.min(68, gauge.height - 37, gauge.width - 12))
                Layout.preferredHeight: Layout.preferredWidth
                Canvas {
                    id: arc
                    anchors.fill: parent
                    antialiasing: true
                    property real fraction: gauge.fraction
                    property color accent: gauge.accent
                    property color track: Qt.alpha(Theme.outlineVariant, 0.42)
                    property bool unavailable: gauge.unavailable
                    onFractionChanged: requestPaint()
                    onAccentChanged: requestPaint()
                    onTrackChanged: requestPaint()
                    onUnavailableChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.clearRect(0, 0, width, height)
                        const start = Math.PI * 0.75
                        const span = Math.PI * 1.5
                        const radius = Math.max(0, width / 2 - 3)
                        ctx.lineWidth = Math.max(2, Math.min(3, width * 0.045))
                        ctx.lineCap = "round"
                        ctx.strokeStyle = track
                        ctx.beginPath()
                        ctx.arc(width / 2, height / 2, radius, start, start + span)
                        ctx.stroke()
                        if (!unavailable && fraction > 0) {
                            ctx.strokeStyle = accent
                            ctx.beginPath()
                            ctx.arc(width / 2, height / 2, radius, start, start + span * fraction)
                            ctx.stroke()
                        }
                    }
                }
                Column {
                    anchors.centerIn: parent
                    spacing: 1
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: gauge.icon
                        color: gauge.accent
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Math.max(8, Math.min(12, dial.width * 0.19))
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: gauge.unavailable ? "—" : gauge.value
                        color: Theme.surfaceText
                        font.family: Config.appearance.monoFontFamily
                        font.pixelSize: Math.max(9, Math.min(14, dial.width * 0.22))
                        font.weight: Font.DemiBold
                    }
                }
            }
            Text {
                Layout.fillWidth: true
                text: gauge.label
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(9, false)
                font.weight: Font.Medium
            }
            Text {
                Layout.fillWidth: true
                visible: gauge.height >= 105
                text: gauge.detail
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                color: Theme.outline
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(8, false)
            }
            Item { Layout.fillHeight: true }
        }
    }

}
