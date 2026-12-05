import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// Battery detail, Quiet style: the charge level is the headline, the four
// estimates sit in one calm grid, and colour appears only when something
// needs attention (low charge, worn battery).
Item {
    id: root

    readonly property bool low: BatteryService.percentageInt <= 15 && BatteryService.onBattery

    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space3

        // Now
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: Theme.space1
            Layout.leftMargin: Theme.space2
            Layout.rightMargin: Theme.space2
            spacing: Theme.space4

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: BatteryService.icon
                color: root.low ? Theme.error : Theme.surfaceText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(40, true)
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space3
                    Text {
                        text: BatteryService.percentageInt + "%"
                        color: root.low ? Theme.error : Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(44)
                        font.weight: Font.Light
                        font.features: { "tnum": 1 }
                    }
                    ColumnLayout {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 0
                        Text {
                            text: BatteryService.statusLabel
                            color: root.low ? Theme.error : Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: root.px(Theme.textBody)
                            font.weight: Font.Medium
                        }
                        Text {
                            text: BatteryService.sourceLabel + "  ·  " + BatteryService.modelLabel
                            color: Theme.surfaceVariantText
                            elide: Text.ElideRight
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: root.px(Theme.textCaption)
                        }
                    }
                    Item { Layout.fillWidth: true }
                }

                LevelTrack {
                    Layout.fillWidth: true
                    implicitHeight: 4
                    value: BatteryService.percentage
                    accent: root.low ? Theme.error : Theme.surfaceText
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
                columnSpacing: Theme.space5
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
