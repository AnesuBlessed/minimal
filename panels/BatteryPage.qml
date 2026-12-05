import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// Battery detail, Quiet style: the charge is a large ring with the reading
// inside, the estimates sit beside it in one calm grid. Colour appears only
// when it means something: accent while charging, red when low, amber/red
// for a worn battery.
Item {
    id: root

    readonly property bool low: BatteryService.percentageInt <= 15 && BatteryService.onBattery
    readonly property color levelColor: root.low ? Theme.error
        : BatteryService.charging ? Theme.primary : Theme.surfaceText

    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space2

        // Now
        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: Math.round(parent.width * 0.34)
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline
            Accessible.role: Accessible.StaticText
            Accessible.name: "Battery " + BatteryService.percentageInt + "%, " + BatteryService.statusLabel

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space4
                spacing: Theme.space3

                RingGauge {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    value: BatteryService.percentage
                    accent: root.levelColor
                    Layout.maximumHeight: 176
                    Layout.alignment: Qt.AlignHCenter
                    thickness: Math.max(4, Math.round(diameter * 0.045))

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 0

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: BatteryService.icon
                            color: root.low ? Theme.error : Theme.surfaceVariantText
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: BatteryService.percentageInt + "%"
                            color: root.low ? Theme.error : Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: root.px(38)
                            font.weight: Font.Light
                            font.features: { "tnum": 1 }
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: BatteryService.statusLabel
                            color: root.low ? Theme.error : Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: root.px(Theme.textSmall)
                            font.weight: Font.Medium
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: BatteryService.sourceLabel + "  ·  " + BatteryService.modelLabel
                    color: Theme.surfaceVariantText
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textCaption)
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline

            GridLayout {
                anchors.fill: parent
                anchors.margins: Theme.space4
                columns: 2
                columnSpacing: Theme.space4
                rowSpacing: Theme.space3

                Stat {
                    label: "Time remaining"
                    value: BatteryService.emptyTimeLabel
                    detail: BatteryService.onBattery
                        ? "Estimated runtime" : "Running from external power"
                    icon: Icons.clock
                }
                Stat {
                    label: "Until charged"
                    value: BatteryService.chargeTimeLabel
                    detail: BatteryService.charging
                        ? "Estimated time to full" : "Connect AC power to charge"
                    icon: Icons.timer
                }
                Stat {
                    label: BatteryService.charging ? "Charge rate" : "Power draw"
                    value: BatteryService.chargeRateLabel
                    detail: "Live battery energy rate"
                    icon: Icons.plugZap
                }
                Stat {
                    label: "Health"
                    value: BatteryService.healthAvailable
                        ? BatteryService.healthPercentageInt + "%" : "Unavailable"
                    detail: BatteryService.healthLabel
                    icon: Icons.battery
                    valueColor: !BatteryService.healthAvailable ? Theme.surfaceText
                        : BatteryService.healthPercentageInt < 65 ? Theme.error
                        : BatteryService.healthPercentageInt < 80 ? Theme.warning
                        : Theme.surfaceText
                }
                Stat {
                    Layout.columnSpan: 2
                    label: "Current capacity"
                    value: BatteryService.capacityLabel
                    icon: Icons.batteryFull
                }
            }
        }
    }

    component Stat: RowLayout {
        id: stat
        property string label: ""
        property string value: ""
        property string detail: ""
        property string icon: ""
        property color valueColor: Theme.surfaceText
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: Theme.space3
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + value + (detail ? ", " + detail : "")

        Text {
            Layout.alignment: Qt.AlignTop
            Layout.topMargin: 2
            text: stat.icon
            color: Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: 1
            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: stat.label
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textSmall)
                }
                Text {
                    text: stat.value
                    color: stat.valueColor
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textSmall)
                    font.weight: Font.Medium
                    font.features: { "tnum": 1 }
                }
            }
            Text {
                Layout.fillWidth: true
                visible: stat.detail.length > 0
                text: stat.detail
                color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                elide: Text.ElideRight
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(Theme.textCaption)
            }
        }
    }
}
