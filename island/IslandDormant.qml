import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// The resting Island: the clock plus one smart slot. The slot shows the single
// most relevant live thing, in priority order, and is empty when nothing is
// going on. It is chosen automatically; there is nothing to configure.
Item {
    id: root
    signal captureRequested()
    // True while the pointer is over an interactive slot, so a click there does
    // not also expand the Island.
    readonly property bool slotHovered: slotHover.hovered && slotKind === "recording"

    readonly property bool batteryLow: BatteryService.available
        && BatteryService.onBattery && BatteryService.percentageInt <= 20
    readonly property string slotKind: CaptureService.recording ? "recording"
        : MediaService.playing ? "media"
        : batteryLow ? "battery"
        : IdleService.inhibited ? "awake"
        : Config.weather.enabled && WeatherService.available ? "weather"
        : ""
    readonly property bool slotVisible: slotKind !== ""

    readonly property real horizontalPadding: Theme.space2
    readonly property real gap: slotVisible ? Config.island.restItemSpacing + 2 : 0
    readonly property real naturalContentWidth: clock.implicitWidth + gap
        + (slotVisible ? slot.implicitWidth : 0)
    readonly property real naturalContentHeight: Math.max(clock.implicitHeight,
        slotVisible ? slot.implicitHeight : 0)
    readonly property real availableContentWidth: Math.max(0,
        width - horizontalPadding * 2)
    // Keep tall glyphs inside the rounded body, even at maximum font scale.
    readonly property real availableContentHeight: Math.max(0, height - 4)
    readonly property real fitScale: Math.min(1,
        naturalContentWidth > 0 ? availableContentWidth / naturalContentWidth : 1,
        naturalContentHeight > 0 ? availableContentHeight / naturalContentHeight : 1)

    readonly property real textSize: Math.round(11 * Config.island.restTextScale)
    readonly property real iconSize: Math.round(12 * Config.island.restIconScale)

    Item {
        id: fittedContent
        objectName: "rest-fitted-content"
        anchors.centerIn: parent
        width: root.naturalContentWidth
        height: parent.height
        scale: root.fitScale

        Behavior on width {
            NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
        }

        Text {
            id: clock
            objectName: "rest-clock"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: ShellState.time
            color: Theme.surfaceText
            // Bebas runs narrow; a few pixels more keeps the same optical size.
            font.family: Typefaces.numeral
            font.pixelSize: Math.round(root.textSize * 1.3)
            font.letterSpacing: 0.4
            font.features: { "tnum": 1 }
        }

        Item {
            id: slot
            objectName: "rest-slot"
            anchors.left: clock.right
            anchors.leftMargin: root.gap
            anchors.verticalCenter: parent.verticalCenter
            visible: root.slotVisible
            implicitWidth: slotLoader.item ? slotLoader.item.implicitWidth : 0
            implicitHeight: slotLoader.item ? slotLoader.item.implicitHeight : 0
            width: implicitWidth
            height: implicitHeight

            Loader {
                id: slotLoader
                anchors.centerIn: parent
                sourceComponent: root.slotKind === "recording" ? recordingSlot
                    : root.slotKind === "media" ? mediaSlot
                    : root.slotKind === "battery" ? batterySlot
                    : root.slotKind === "awake" ? awakeSlot
                    : root.slotKind === "weather" ? weatherSlot : null
            }

            HoverHandler { id: slotHover }
            TapHandler {
                enabled: root.slotKind === "recording"
                onTapped: root.captureRequested()
            }
        }
    }

    component SlotLabel: Text {
        color: Theme.surfaceVariantText
        font.family: Config.appearance.fontFamily
        font.pixelSize: root.textSize
        font.weight: Font.Medium
        font.features: { "tnum": 1 }
    }
    component SlotIcon: Text {
        color: Theme.surfaceVariantText
        font.family: Icons.family
        font.pixelSize: root.iconSize
    }

    Component {
        id: recordingSlot
        RowLayout {
            spacing: 5
            RecordingDot {
                active: true
                dotSize: Math.round(7 * Config.island.restIconScale)
                Layout.preferredWidth: dotSize
                Layout.preferredHeight: dotSize
            }
            SlotLabel { text: CaptureService.elapsedLabel; color: Theme.error }
        }
    }

    Component {
        id: mediaSlot
        // Three quiet level bars: motion says "music is playing" without text.
        Row {
            id: bars
            objectName: "rest-media-bars"
            readonly property bool animate: !Config.appearance.reducedMotion
            spacing: 2
            height: root.iconSize
            Repeater {
                model: [0.55, 1, 0.7]
                Rectangle {
                    id: bar
                    required property real modelData
                    required property int index
                    property real level: modelData
                    width: 2.5
                    height: Math.max(3, bars.height * level)
                    anchors.bottom: parent.bottom
                    radius: width / 2
                    color: Theme.surfaceText
                    SequentialAnimation on level {
                        running: bars.animate
                        loops: Animation.Infinite
                        NumberAnimation { to: 0.3; duration: 380 + bar.index * 90; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1; duration: 420 + bar.index * 70; easing.type: Easing.InOutSine }
                    }
                }
            }
        }
    }

    Component {
        id: batterySlot
        RowLayout {
            readonly property color tone: BatteryService.percentageInt <= 10
                ? Theme.error : Theme.warning
            spacing: 4
            SlotIcon { text: Icons.batteryWarning; color: parent.tone }
            SlotLabel { text: BatteryService.percentageInt + "%"; color: parent.tone }
        }
    }

    Component {
        id: awakeSlot
        SlotIcon { text: Icons.coffee }
    }

    Component {
        id: weatherSlot
        RowLayout {
            spacing: 4
            SlotIcon { text: WeatherService.icon }
            SlotLabel { text: WeatherService.temperatureLabel }
        }
    }
}
