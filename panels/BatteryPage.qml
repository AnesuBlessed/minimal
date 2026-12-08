import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// Battery detail, Quiet style. On the left the charge itself: a large
// reading over a battery-shaped gauge, with the clock time it runs out (or
// is full). On the right what it has been doing: the charge over the last
// three hours, three readings (power, health, capacity) and the power
// profile, which is what you reach for when the battery is low.
// Colour appears only when it means something: accent while charging, red
// when low, amber/red for a worn battery.
Item {
    id: root

    readonly property bool low: BatteryService.percentageInt <= 15 && BatteryService.onBattery
    readonly property color levelColor: root.low ? Theme.error
        : BatteryService.charging ? Theme.primary : Theme.surfaceText

    // "Empty around 21:40" / "Full by 19:10", from the estimate and the clock.
    readonly property string etaLabel: {
        const seconds = BatteryService.timeRemaining
        if (BatteryService.fullyCharged)
            return "Fully charged"
        if (!Number.isFinite(seconds) || seconds <= 0)
            return BatteryService.onBattery ? "Estimating" : "Plugged in"
        const at = Qt.formatDateTime(new Date(ShellState.now.getTime() + seconds * 1000),
            Config.appearance.use24HourClock ? "HH:mm" : "h:mm AP")
        return BatteryService.charging ? "Full by " + at : "Empty around " + at
    }

    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    // The history is only gathered while this page is on screen.
    Binding {
        target: BatteryService
        property: "historyWanted"
        value: root.visible
    }

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space2

        // Now
        Rectangle {
            id: nowCard
            Layout.fillHeight: true
            Layout.preferredWidth: Math.round(parent.width * 0.38)
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline
            Accessible.role: Accessible.StaticText
            Accessible.name: "Battery " + BatteryService.percentageInt + "%, "
                + BatteryService.statusLabel + ", " + root.etaLabel

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space4
                spacing: Theme.space2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    Text {
                        text: BatteryService.icon
                        color: root.low ? Theme.error : BatteryService.charging
                            ? Theme.primary : Theme.surfaceVariantText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                    }
                    Kicker {
                        Layout.fillWidth: true
                        objectName: "battery-source"
                        text: BatteryService.charging ? "Charging"
                            : BatteryService.onBattery ? "On battery" : "On AC power"
                        color: Theme.surfaceText
                    }
                }

                Item { Layout.fillHeight: true }

                // The reading: Bebas numerals, the percent sign smaller.
                Row {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        id: reading
                        objectName: "battery-reading"
                        text: BatteryService.percentageInt
                        color: root.low ? Theme.error : Theme.surfaceText
                        font.family: Typefaces.numeral
                        font.pixelSize: root.px(Math.min(92, nowCard.height * 0.27))
                        font.letterSpacing: 1
                    }
                    Text {
                        anchors.baseline: reading.baseline
                        text: "%"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.numeral
                        font.pixelSize: reading.font.pixelSize * 0.42
                    }
                }

                Text {
                    Layout.fillWidth: true
                    objectName: "battery-status"
                    text: BatteryService.statusLabel
                    color: root.low ? Theme.error : Theme.surfaceText
                    elide: Text.ElideRight
                    font.family: Typefaces.softMedium
                    font.weight: Font.Medium
                    font.pixelSize: root.px(Theme.textBody + 2)
                }
                Text {
                    Layout.fillWidth: true
                    objectName: "battery-eta"
                    text: root.etaLabel
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textSmall)
                }

                Item { Layout.preferredHeight: Theme.space2 }

                BatteryGauge {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.max(34, Math.min(46, nowCard.height * 0.13))
                    level: BatteryService.percentage
                    accent: root.levelColor
                    charging: BatteryService.charging
                }

                Text {
                    Layout.fillWidth: true
                    text: BatteryService.modelLabel
                    color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textCaption)
                }
            }
        }

        // What it has been doing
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
                        text: "Last 3 hours"
                    }
                    Text {
                        objectName: "battery-trend"
                        readonly property real change: BatteryService.hourlyChange
                        visible: Number.isFinite(change)
                        text: (change > 0.5 ? "+" : change < -0.5 ? "\u2212" : "")
                            + Math.abs(Math.round(change)) + "% in the last hour"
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
                        objectName: "battery-history"
                        anchors.fill: parent
                        anchors.bottomMargin: axis.height + 4
                        values: BatteryService.history
                        capacity: BatteryService.historyBuckets
                        maxValue: 1
                        lineColor: root.levelColor
                        fillOpacity: 0.22
                        lineWidth: 2
                    }
                    // Low-battery line.
                    Rectangle {
                        x: 0
                        width: graph.width
                        y: graph.y + graph.height * (1 - 0.15)
                        height: 1
                        color: Qt.alpha(Theme.error, 0.35)
                    }
                    Text {
                        anchors.centerIn: graph
                        visible: BatteryService.history.length < 2
                        text: "Gathering charge history"
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
                    }
                    // Hour marks under the graph, each at its own place.
                    Item {
                        id: axis
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: Math.ceil(root.px(Theme.textCaption - 1) * 1.4)
                        Repeater {
                            model: ["3h ago", "2h", "1h", "Now"]
                            Text {
                                required property string modelData
                                required property int index
                                x: Math.max(0, Math.min(axis.width - width,
                                    axis.width * index / 3 - width / 2))
                                text: modelData
                                color: Qt.alpha(Theme.surfaceVariantText, 0.75)
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: root.px(Theme.textCaption - 1)
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    Reading {
                        label: BatteryService.charging ? "Charge rate" : "Power draw"
                        value: BatteryService.chargeRateLabel
                        icon: Icons.plugZap
                    }
                    Reading {
                        label: "Health"
                        value: BatteryService.healthAvailable
                            ? BatteryService.healthPercentageInt + "%" : "Unknown"
                        detail: BatteryService.healthAvailable ? BatteryService.healthLabel : ""
                        icon: Icons.battery
                        valueColor: !BatteryService.healthAvailable ? Theme.surfaceText
                            : BatteryService.healthPercentageInt < 65 ? Theme.error
                            : BatteryService.healthPercentageInt < 80 ? Theme.warning
                            : Theme.surfaceText
                    }
                    Reading {
                        label: "Capacity"
                        value: BatteryService.capacityLabel
                        icon: Icons.batteryFull
                    }
                }

                PowerProfileChooser {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 40
                    visible: PowerProfileService.available
                }
            }
        }
    }

    // A battery drawn as a shape: a rounded body with a terminal nub, filled
    // to the charge level, quarter marks inside. The fill eases to a new
    // level; a bolt sits on it while charging.
    component BatteryGauge: Item {
        id: gauge
        property real level: 0
        property color accent: Theme.surfaceText
        property bool charging: false
        readonly property real nubWidth: Math.max(4, Math.round(height * 0.12))
        Accessible.ignored: true

        Rectangle {
            id: body
            width: parent.width - gauge.nubWidth - 2
            height: parent.height
            radius: Math.round(height * 0.26)
            color: Theme.track
            border.width: 1
            border.color: Theme.hairline

            Rectangle {
                id: fill
                x: 3
                y: 3
                height: parent.height - 6
                radius: Math.max(2, body.radius - 3)
                width: Math.max(radius * 2, (parent.width - 6) * Math.max(0, Math.min(1, gauge.level)))
                color: gauge.accent
                opacity: gauge.level > 0.005 ? 1 : 0
                Behavior on width {
                    NumberAnimation { duration: Animations.large; easing.type: Animations.emphasizedEase }
                }
                Behavior on color { ColorAnimation { duration: Animations.normal } }
            }

            Repeater {
                model: 3
                Rectangle {
                    required property int index
                    x: Math.round(body.width * (index + 1) / 4)
                    y: Math.round(body.height * 0.3)
                    width: 1
                    height: Math.round(body.height * 0.4)
                    color: x < fill.x + fill.width ? Qt.alpha(Theme.foregroundFor(gauge.accent), 0.25)
                        : Theme.hairline
                }
            }

            Text {
                anchors.centerIn: parent
                visible: gauge.charging
                text: Icons.zap
                color: gauge.level > 0.5 ? Theme.foregroundFor(gauge.accent) : Theme.surfaceText
                font.family: Icons.family
                font.pixelSize: Math.round(body.height * 0.5)
            }
        }
        Rectangle {
            anchors.left: body.right
            anchors.leftMargin: 2
            anchors.verticalCenter: body.verticalCenter
            width: gauge.nubWidth
            height: Math.round(body.height * 0.38)
            radius: Math.min(width, height) / 2
            color: gauge.level >= 0.995 ? gauge.accent : Theme.track
        }
    }

    component Reading: Rectangle {
        id: reading
        property string label: ""
        property string value: ""
        property string detail: ""
        property string icon: ""
        property color valueColor: Theme.surfaceText
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.preferredHeight: column.implicitHeight + Theme.space3 * 2
        radius: Theme.radiusMedium
        color: Theme.fillSubtle
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + value + (detail ? ", " + detail : "")

        ColumnLayout {
            id: column
            anchors.fill: parent
            anchors.margins: Theme.space3
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space1 + 2
                Text {
                    text: reading.icon
                    color: Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall - 2, true)
                }
                Kicker {
                    Layout.fillWidth: true
                    text: reading.label
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space1 + 2
                Text {
                    Layout.alignment: Qt.AlignBaseline
                    text: reading.value
                    color: reading.valueColor
                    // Jost keeps unit case ("Wh", "4h 20m"); Bebas has no lowercase.
                    font.family: Typefaces.softMedium
                    font.weight: Font.Medium
                    font.pixelSize: root.px(Theme.textBody + 3)
                }
                Text {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignBaseline
                    visible: reading.detail.length > 0
                    text: reading.detail
                    color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: root.px(Theme.textCaption)
                }
            }
        }
    }
}
