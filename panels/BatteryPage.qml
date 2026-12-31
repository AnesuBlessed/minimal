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
Item {
    id: root

    readonly property color levelColor: BatteryService.levelColor

    // "Empty around 21:40" / "Full by 19:10", from the estimate and the clock.
    readonly property string etaLabel: {
        const seconds = BatteryService.timeRemaining
        if (BatteryService.heldAtLimit)
            return "Paused at the limit to protect the battery"
        // UPower times a charge to 100%; with a limit it stops earlier.
        if (BatteryService.charging && BatteryCareService.limitPercent > 0)
            return "Charging to " + BatteryCareService.limitPercent + "%"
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

    // Each output can have its own page. A hidden or evicted page only
    // releases its own request, even if a different output is still open.
    property bool historyHeld: false
    function updateHistoryHold(): void {
        if (visible === historyHeld)
            return
        historyHeld = visible
        if (historyHeld)
            BatteryService.acquireHistory()
        else
            BatteryService.releaseHistory()
    }
    onVisibleChanged: updateHistoryHold()
    Component.onCompleted: updateHistoryHold()
    Component.onDestruction: if (historyHeld) BatteryService.releaseHistory()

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
                        color: root.levelColor
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                    }
                    Kicker {
                        objectName: "battery-source"
                        text: BatteryService.charging ? "Charging"
                            : BatteryService.onBattery ? "On battery" : "On AC power"
                        color: Theme.surfaceText
                    }
                    Text {
                        Layout.fillWidth: true
                        text: BatteryService.modelLabel
                        horizontalAlignment: Text.AlignRight
                        color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                        elide: Text.ElideRight
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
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
                        color: root.levelColor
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
                    color: root.levelColor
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

                BatteryGauge {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.max(34, Math.min(46, nowCard.height * 0.13))
                    level: BatteryService.percentage
                    limit: BatteryCareService.limitPercent / 100
                    accent: root.levelColor
                    charging: BatteryService.charging
                }

                // Choose the limit right here (also in Settings, Power & Idle).
                ChargeLimitChooser {
                    objectName: "battery-limit"
                    Layout.fillWidth: true
                    visible: BatteryService.available
                    px: size => root.px(size)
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

                    ReadingTile {
                        label: BatteryService.charging ? "Charge rate" : "Power draw"
                        value: BatteryService.chargeRateLabel
                        icon: Icons.plugZap
                    }
                    ReadingTile {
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
                    ReadingTile {
                        label: "Capacity"
                        value: BatteryService.capacityLabel
                        icon: Icons.batteryFull
                    }
                }

                PowerProfileChooser {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 40
                    visible: PowerProfileService.available || PowerProfileService.hint.length > 0
                }
                Text {
                    Layout.fillWidth: true
                    objectName: "battery-profile-hint"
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

    // A battery drawn as a shape: a rounded body with a terminal nub, filled
    // to the charge level, quarter marks inside. The fill eases to a new
    // level; a bolt sits on it while charging.
    component BatteryGauge: Item {
        id: gauge
        property real level: 0
        // The charge limit (0..1; 0 = none): a mark where charging stops.
        property real limit: 0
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

            Rectangle {
                objectName: "battery-limit-mark"
                visible: gauge.limit > 0 && gauge.limit < 1
                x: Math.round(3 + (body.width - 6) * gauge.limit) - 1
                y: 1
                width: 2
                height: body.height - 2
                radius: 1
                color: Qt.alpha(Theme.surfaceText, 0.55)
            }

            Text {
                id: chargingBolt
                anchors.centerIn: parent
                visible: gauge.charging
                text: Icons.zap
                color: gauge.level > 0.5 ? Theme.foregroundFor(gauge.accent) : Theme.surfaceText
                font.family: Icons.family
                font.pixelSize: Math.round(body.height * 0.5)
                // Charging breathes, slowly and only while it is true: the
                // pulse stops when the gauge hides, charging ends or
                // reduced motion asks for stillness.
                SequentialAnimation on opacity {
                    running: chargingBolt.visible && gauge.visible && gauge.charging
                        && !Config.appearance.reducedMotion
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.45; duration: Animations.breathe / 2; easing.type: Animations.standardEase }
                    NumberAnimation { to: 1; duration: Animations.breathe / 2; easing.type: Animations.standardEase }
                    onStopped: chargingBolt.opacity = 1
                }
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
}
