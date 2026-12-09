import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// Power, for a computer without a battery (a desktop PC): the Battery tab
// becomes this page. On the left the power mode itself, large, with what it
// does; on the right the processor load it shapes, three readings and the
// chooser. A UPS that UPower knows about takes the last reading.
// Same build as the Battery page so the two feel like one place.
Item {
    id: root

    readonly property var ups: BatteryService.ups
    readonly property int level: PowerProfileService.profileId === "power-saver" ? 1
        : PowerProfileService.profileId === "performance" ? 3 : 2
    readonly property string modeDetail: !PowerProfileService.available
        ? "Power modes are unavailable"
        : PowerProfileService.profileId === "power-saver"
            ? "Cooler and quieter, slower under load"
        : PowerProfileService.profileId === "performance"
            ? "Full speed, more heat and fan noise"
        : "Fast when needed, quiet when idle"

    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space2

        // The power mode
        Rectangle {
            id: modeCard
            Layout.fillHeight: true
            Layout.preferredWidth: Math.round(parent.width * 0.38)
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline
            Accessible.role: Accessible.StaticText
            Accessible.name: "On AC power. Power mode "
                + (PowerProfileService.available ? PowerProfileService.profileName : "unavailable")
                + ", " + root.modeDetail

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space4
                spacing: Theme.space2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    Text {
                        text: Icons.plugZap
                        color: Theme.surfaceVariantText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                    }
                    Kicker {
                        Layout.fillWidth: true
                        objectName: "power-source"
                        text: "On AC power"
                        color: Theme.surfaceText
                    }
                }

                Item { Layout.fillHeight: true }

                Text {
                    Layout.fillWidth: true
                    Layout.preferredHeight: root.px(Math.min(72, modeCard.height * 0.22))
                    objectName: "power-mode"
                    text: PowerProfileService.available ? PowerProfileService.profileName : "AC power"
                    color: PowerProfileService.profileId === "performance"
                        && PowerProfileService.available ? Theme.primary : Theme.surfaceText
                    font.family: Typefaces.numeral
                    font.pixelSize: root.px(Math.min(72, modeCard.height * 0.22))
                    font.letterSpacing: 1
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 18
                    verticalAlignment: Text.AlignBottom
                    Behavior on color { ColorAnimation { duration: Animations.normal } }
                }

                Text {
                    Layout.fillWidth: true
                    objectName: "power-mode-detail"
                    text: root.modeDetail
                    color: Theme.surfaceText
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    font.family: Typefaces.softMedium
                    font.weight: Font.Medium
                    font.pixelSize: root.px(Theme.textBody + 2)
                }
                Text {
                    Layout.fillWidth: true
                    text: "Desktop computer · no battery"
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textSmall)
                }

                Item { Layout.preferredHeight: Theme.space2 }

                // Three steps, lit up to the current mode.
                RowLayout {
                    id: steps
                    readonly property real barHeight: Math.max(8, Math.min(12, modeCard.height * 0.035))
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: barHeight
                    Layout.maximumHeight: barHeight
                    spacing: Theme.space1
                    Accessible.ignored: true
                    Repeater {
                        model: 3
                        Rectangle {
                            required property int index
                            Layout.fillWidth: true
                            Layout.preferredHeight: steps.barHeight
                            radius: height / 2
                            color: PowerProfileService.available && index < root.level
                                ? (root.level === 3 ? Theme.primary : Theme.surfaceText)
                                : Theme.track
                            Behavior on color { ColorAnimation { duration: Animations.normal } }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: SystemService.cpuModel
                    color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textCaption)
                }
            }
        }

        // What the mode shapes
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space4
                spacing: Theme.space3

                RowLayout {
                    Layout.fillWidth: true
                    Kicker {
                        Layout.fillWidth: true
                        text: "Processor load"
                    }
                    Text {
                        objectName: "power-cpu-now"
                        visible: SystemService.cpuAvailable
                        text: SystemService.cpuPercent + "% now"
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
                        font.features: { "tnum": 1 }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 56

                    HistoryGraph {
                        id: graph
                        objectName: "power-cpu-history"
                        anchors.fill: parent
                        values: SystemService.cpuHistory
                        capacity: SystemService.historyLength
                        maxValue: 1
                        lineColor: SystemService.cpuPercent >= 90 ? Theme.error : Theme.surfaceText
                        fillOpacity: 0.22
                        lineWidth: 2
                    }
                    Text {
                        anchors.centerIn: graph
                        visible: SystemService.cpuHistory.length < 2
                        text: "Measuring"
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    ReadingTile {
                        label: "Processor"
                        value: SystemService.cpuAvailable ? SystemService.cpuPercent + "%" : "Unknown"
                        icon: Icons.cpu
                    }
                    ReadingTile {
                        label: "Temperature"
                        value: SystemService.temperatureAvailable
                            ? SystemService.temperatureInt + "°C" : "Unknown"
                        icon: Icons.thermometer
                        valueColor: SystemService.temperatureAvailable
                            && SystemService.temperatureInt >= 85 ? Theme.error : Theme.surfaceText
                    }
                    ReadingTile {
                        objectName: "power-third-reading"
                        label: root.ups ? "UPS" : "Uptime"
                        value: root.ups ? Math.round(root.ups.percentage * 100) + "%"
                            : (SystemService.uptimeLabel || "Unknown")
                        detail: root.ups ? BatteryService.upsStateLabel : ""
                        icon: root.ups ? Icons.batteryFull : Icons.clock
                    }
                }

                PowerProfileChooser {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 40
                }
                Text {
                    Layout.fillWidth: true
                    objectName: "power-profile-hint"
                    visible: PowerProfileService.hint.length > 0
                    text: PowerProfileService.hint
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textCaption)
                }
            }
        }
    }
}
