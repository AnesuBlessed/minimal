import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// The resting Island: the clock, one smart slot and a small status tray.
//
// The slot shows the single most relevant live thing, in priority order:
//   countdown   a delayed screenshot is about to be taken (tap cancels)
//   recording   screen recording, with the elapsed time (tap opens Capture)
//   battery     10% or less on battery: beats music, it needs action now
//   media       level bars and the track title (tap opens Media)
//   charging    for a few seconds after the charger is plugged in
//   battery     20% or less on battery
//   weather     temperature, or "Rain 16:00" when rain is due within three
//               hours and it is not raining yet
// and is empty when nothing is going on.
//
// The tray holds quiet, persistent states that change how the desktop
// behaves but are easy to forget: muted output, Do Not Disturb and keep
// awake. They are dim icons, never text, so the slot stays the focus.
// An orange dot before the clock means an app is recording a microphone.
// Everything is chosen automatically; there is nothing to configure.
//
// Changes move instead of jumping: the old slot content fades and drifts
// up, then the new one rises in; the slot and tray widths ease to their
// new size and the clock glides to stay centred. Sizes and fitScale are
// computed from the target content straight away; only the drawing
// follows. Only the visible playback indicator loops during music.
Item {
    id: root
    signal captureRequested()
    signal mediaRequested()
    property bool motionVisible: true

    // The media bars' spectrum hold lives here, not on the slot
    // instance: slot content unloads/reloads during front/back
    // cross-fades, and a lost edge-triggered hold (shared count at
    // zero while an instance still believes it holds) froze the
    // generator for good. This root outlives every slot instance.
    readonly property bool spectrumWanted: slotKind === "media"
        && MediaService.playing && motionVisible && visible && enabled
    property bool spectrumHolding: false
    function updateSpectrumHold(): void {
        if (spectrumWanted) {
            if (!spectrumHolding) {
                spectrumHolding = true
                AudioSpectrum.acquire()
            } else if (AudioSpectrum.users === 0) {
                // The shared count was lost (a missed edge, or a
                // release from elsewhere): take the hold again so
                // the generator cannot stay stopped while wanted.
                AudioSpectrum.acquire()
            }
        } else if (spectrumHolding) {
            spectrumHolding = false
            AudioSpectrum.release()
        }
    }
    onSpectrumWantedChanged: updateSpectrumHold()
    Component.onCompleted: updateSpectrumHold()
    // Reconcile every second: the edge-triggered calls above are
    // enough normally, this only heals a lost count.
    Timer {
        interval: 1000; repeat: true; running: root.visible
        onTriggered: root.updateSpectrumHold()
    }
    Component.onDestruction: if (spectrumHolding) {
        spectrumHolding = false
        AudioSpectrum.release()
    }

    // A short pause or track change should not swap in weather for a frame.
    Connections {
        target: MediaService
        function onPlayingChanged(): void {
            if (MediaService.playing) pauseGrace.stop()
            else pauseGrace.restart()
        }
    }
    Timer { id: pauseGrace; interval: 3500 }
    // True while the pointer is over an interactive slot, so a click there does
    // not also expand the Island.
    readonly property bool slotHovered: slotHover.hovered && slotInteractive
    readonly property bool slotInteractive: slotKind === "recording"
        || slotKind === "countdown" || slotKind === "media"

    // Only a battery that really drains: not the 0% UPower lists before the
    // charge is known, nor a phantom battery some desktop boards report.
    readonly property bool batteryLow: BatteryService.available
        && BatteryService.onBattery && BatteryService.percentageInt <= 20
        && BatteryService.readingValid && BatteryService.dischargeMeasured
    readonly property bool batteryCritical: batteryLow
        && BatteryService.percentageInt <= 10
    // Set for a few seconds when the charger is connected.
    property bool chargingNotice: false
    readonly property var rainSoon: upcomingPrecipitation(
        WeatherService.hourlyForecast, WeatherService.weatherCode)

    // A temporary notification head can mirror the resting slot directly.
    property string slotKind: CaptureService.countdownRemaining > 0 ? "countdown"
        : CaptureService.recording ? "recording"
        : batteryCritical ? "battery"
        : MediaService.playing ? "media"
        : chargingNotice && BatteryService.charging ? "charging"
        : batteryLow ? "battery"
        : pauseGrace.running && MediaService.paused ? "media"
        : Config.weather.enabled && WeatherService.available ? "weather"
        : ""
    readonly property bool slotVisible: slotKind !== ""

    readonly property var trayItems: {
        const items = []
        if (AudioService.available && AudioService.muted)
            items.push({ key: "muted", icon: Icons.volumeMute })
        if (NotificationService.doNotDisturb)
            items.push({ key: "dnd", icon: Icons.bellOff })
        if (IdleService.inhibited)
            items.push({ key: "awake", icon: Icons.coffee })
        return items
    }
    readonly property bool trayVisible: trayItems.length > 0
    // Every tray icon sits in a square cell, so the tray's final width is
    // known before its icons have finished easing in.
    readonly property real trayCell: Math.round(iconSize * 0.92) + 2
    readonly property real traySpacing: Math.max(2, Math.round(iconSize * 0.25))
    readonly property real trayNaturalWidth: trayItems.length * trayCell
        + Math.max(0, trayItems.length - 1) * traySpacing

    readonly property real horizontalPadding: Theme.space2
    readonly property real gap: slotVisible ? Config.island.restItemSpacing + 2 : 0
    readonly property real trayGap: trayVisible ? Config.island.restItemSpacing + 2 : 0
    // An app is recording a microphone: a small dot before the clock, always
    // shown, whatever else the Island is showing.
    readonly property bool micVisible: AudioService.microphoneInUse
    readonly property real micDotSize: Math.max(5, Math.round(iconSize * 0.5))
    readonly property real micGap: micVisible ? Math.max(4, Math.round(iconSize * 0.4)) : 0
    readonly property real naturalContentWidth: (micVisible ? micDotSize : 0) + micGap
        + clock.implicitWidth + gap
        + (slotVisible ? slot.implicitWidth : 0)
        + trayGap + trayNaturalWidth
    readonly property real naturalContentHeight: Math.max(clock.implicitHeight,
        slotVisible ? slot.implicitHeight : 0, trayVisible ? trayCell : 0)
    readonly property real availableContentWidth: Math.max(0,
        width - horizontalPadding * 2)
    // Room left for the slot once the clock and tray are placed; the media
    // title is cut to this so a long title elides instead of shrinking the
    // whole Island.
    readonly property real slotBudget: Math.max(Math.round(textSize * 4),
        availableContentWidth - clock.implicitWidth - gap - trayGap
            - trayNaturalWidth - (micVisible ? micDotSize : 0) - micGap)
    // Keep tall glyphs inside the rounded body, even at maximum font scale.
    readonly property real availableContentHeight: Math.max(0, height - 4)
    readonly property real fitScale: Math.min(1,
        naturalContentWidth > 0 ? availableContentWidth / naturalContentWidth : 1,
        naturalContentHeight > 0 ? availableContentHeight / naturalContentHeight : 1)

    readonly property real textSize: Math.round(11 * Config.island.restTextScale)
    readonly property real iconSize: Math.round(12 * Config.island.restIconScale)

    // The two layers the slot cross-fades between: the front one shows
    // slotKind, the back one fades out whatever was there before.
    property int frontLayer: 0
    readonly property Loader frontLoader: frontLayer === 0 ? layerA : layerB
    readonly property Loader backLoader: frontLayer === 0 ? layerB : layerA

    function slotComponent(kind: string): Component {
        return kind === "countdown" ? countdownSlot
            : kind === "recording" ? recordingSlot
            : kind === "media" ? mediaSlot
            : kind === "charging" ? chargingSlot
            : kind === "battery" ? batterySlot
            : kind === "weather" ? weatherSlot : null
    }

    onSlotKindChanged: {
        if (frontLoader.kind === slotKind)
            return
        backLoader.kind = slotKind
        frontLayer = frontLayer === 0 ? 1 : 0
    }

    // The first wet hour among the next three, if it is dry now. Returns
    // { label, icon, time } or null. Hour 0 is the current hour.
    function upcomingPrecipitation(hours: var, currentCode: int): var {
        const wet = code => code >= 51 && code <= 99
        if (!hours || hours.length < 2 || wet(currentCode))
            return null
        if (Number(hours[0]?.precipitation) >= 60 && wet(Number(hours[0]?.code)))
            return null
        for (let index = 1; index <= 3 && index < hours.length; index++) {
            const hour = hours[index]
            const code = Number(hour?.code)
            if (Number(hour?.precipitation) >= 60 && wet(code)) {
                const snow = (code >= 71 && code <= 77) || code === 85 || code === 86
                return {
                    label: code >= 95 ? "Storm" : snow ? "Snow" : "Rain",
                    icon: code >= 95 ? Icons.cloudLightning
                        : snow ? Icons.cloudSnow : Icons.cloudRain,
                    time: String(hour.time || "")
                }
            }
        }
        return null
    }

    Connections {
        target: BatteryService
        function onChargingChanged(): void {
            root.chargingNotice = BatteryService.charging
            if (BatteryService.charging)
                chargingTimer.restart()
            else
                chargingTimer.stop()
        }
    }
    Timer {
        id: chargingTimer
        interval: 6000
        onTriggered: root.chargingNotice = false
    }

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
        Behavior on scale {
            NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
        }

        Rectangle {
            id: micDot
            objectName: "rest-microphone"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: root.micVisible ? root.micDotSize : 0
            height: root.micDotSize
            radius: height / 2
            color: Theme.warning
            opacity: root.micVisible ? 1 : 0
            visible: opacity > 0.01
            Accessible.role: Accessible.Indicator
            Accessible.name: "Microphone in use: " + AudioService.microphoneUsers.join(", ")
            Behavior on width {
                NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
            }
            Behavior on opacity { NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic } }
        }

        Text {
            id: clock
            objectName: "rest-clock"
            anchors.left: micDot.right
            anchors.leftMargin: root.micGap
            anchors.verticalCenter: parent.verticalCenter
            text: ShellState.time
            color: Theme.surfaceText
            // Bebas runs narrow; a few pixels more keeps the same optical size.
            font.family: Typefaces.numeral
            font.pixelSize: Math.round(root.textSize * 1.4)
            font.letterSpacing: 0.4
            font.features: { "tnum": 1 }
        }

        Item {
            id: slot
            objectName: "rest-slot"
            anchors.left: clock.right
            anchors.leftMargin: root.gap
            anchors.verticalCenter: parent.verticalCenter
            // Stays drawn while the last content fades out.
            visible: root.slotVisible || width > 0.5
            implicitWidth: root.frontLoader.item ? root.frontLoader.item.implicitWidth : 0
            implicitHeight: Math.max(layerA.item ? layerA.item.implicitHeight : 0,
                layerB.item ? layerB.item.implicitHeight : 0)
            width: root.slotVisible ? implicitWidth : 0
            height: implicitHeight

            Behavior on anchors.leftMargin {
                NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
            }
            Behavior on width {
                NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
            }

            // Clips sideways only, so outgoing text never spills onto the
            // tray while the slot narrows; the extra height leaves room for
            // the vertical drift.
            Item {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: parent.height + root.textSize * 2
                clip: true

                SlotLayer {
                    id: layerA
                    objectName: "rest-slot-layer-a"
                    front: root.frontLayer === 0
                    Component.onCompleted: kind = root.slotKind
                }
                SlotLayer {
                    id: layerB
                    objectName: "rest-slot-layer-b"
                    front: root.frontLayer === 1
                }
            }

            HoverHandler {
                id: slotHover
                cursorShape: root.slotInteractive ? Qt.PointingHandCursor : Qt.ArrowCursor
            }
            TapHandler {
                enabled: root.slotInteractive
                onTapped: {
                    if (root.slotKind === "countdown")
                        CaptureService.cancelCountdown()
                    else if (root.slotKind === "recording")
                        root.captureRequested()
                    else if (root.slotKind === "media")
                        root.mediaRequested()
                }
            }
        }

        // Fixed cells in a fixed order: an icon that turns on grows its cell
        // and fades in, so its neighbours slide aside instead of jumping.
        Row {
            id: tray
            objectName: "rest-tray"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: width > 0.5

            Repeater {
                model: [
                    { key: "muted", icon: Icons.volumeMute },
                    { key: "dnd", icon: Icons.bellOff },
                    { key: "awake", icon: Icons.coffee }
                ]
                Item {
                    id: trayCell
                    required property var modelData
                    readonly property bool on: root.trayItems.some(
                        item => item.key === modelData.key)
                    // The spacing before this cell belongs to it, so it grows
                    // and shrinks together with the icon.
                    readonly property bool leading: root.trayItems.length > 0
                        && root.trayItems[0].key !== modelData.key
                    objectName: "rest-tray-cell-" + modelData.key
                    width: on ? root.trayCell + (leading ? root.traySpacing : 0) : 0
                    height: root.trayCell
                    clip: true

                    Behavior on width {
                        NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
                    }

                    SlotIcon {
                        objectName: trayCell.on ? "rest-tray-" + trayCell.modelData.key : ""
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: root.trayCell
                        horizontalAlignment: Text.AlignHCenter
                        text: trayCell.modelData.icon
                        color: trayCell.modelData.key === "awake" ? Theme.honey
                            : Qt.alpha(Theme.surfaceVariantText, 0.82)
                        SequentialAnimation on rotation {
                            running: trayCell.modelData.key === "awake" && trayCell.on
                                && root.enabled && root.motionVisible && !Config.appearance.reducedMotion
                            NumberAnimation { to: -12; duration: 140; easing.type: Easing.OutSine }
                            NumberAnimation { to: 0; duration: 220; easing.type: Easing.OutBack }
                            onStopped: trayIcon.rotation = 0
                        }
                        id: trayIcon
                        font.pixelSize: Math.round(root.iconSize * 0.92)
                        opacity: trayCell.on ? 1 : 0
                        scale: trayCell.on ? 1 : 0.6
                        Behavior on opacity {
                            NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
                        }
                        Behavior on scale {
                            NumberAnimation { duration: Animations.normal; easing.type: Animations.emphasizedEase }
                        }
                    }
                }
            }
        }
    }

    // One slot layer. Dropping to the back lets the old content drift up
    // and fade quickly, then unloads it so nothing hidden keeps updating.
    // Becoming the front layer lifts the new content in from just below,
    // after a short pause so the two never read on top of each other.
    component SlotLayer: Loader {
        id: layer
        property string kind: ""
        property bool front: false
        property real drift: 0
        readonly property real driftDistance: Math.max(3, Math.round(root.textSize * 0.4))
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: drift
        sourceComponent: kind === "" ? null : root.slotComponent(kind)
        opacity: 0
        z: front ? 1 : 0

        onFrontChanged: {
            if (front) {
                leave.stop()
                drift = driftDistance
                enter.restart()
            } else {
                enter.stop()
                leave.restart()
            }
        }
        Component.onCompleted: {
            if (front)
                opacity = 1
        }

        SequentialAnimation {
            id: enter
            PauseAnimation { duration: Math.round(Animations.fast * 0.6) }
            ParallelAnimation {
                NumberAnimation {
                    target: layer; property: "opacity"; to: 1
                    duration: Animations.normal; easing.type: Animations.emphasizedEase
                }
                NumberAnimation {
                    target: layer; property: "drift"; to: 0
                    duration: Animations.normal; easing.type: Animations.emphasizedEase
                }
            }
        }
        SequentialAnimation {
            id: leave
            ParallelAnimation {
                NumberAnimation {
                    target: layer; property: "opacity"; to: 0
                    duration: Math.round(Animations.fast * 0.6); easing.type: Easing.InQuad
                }
                NumberAnimation {
                    target: layer; property: "drift"; to: -layer.driftDistance
                    duration: Math.round(Animations.fast * 0.6); easing.type: Easing.InQuad
                }
            }
            ScriptAction {
                script: {
                    if (!layer.front)
                        layer.kind = ""
                }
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
    // Keep the percentage visible when the tray leaves no room for an ETA.
    readonly property string batteryPercent: BatteryService.percentageInt + "%"
    readonly property string batteryText: BatteryService.timeLabel
        && estimate.advanceWidth <= slotBudget - iconSize - 4 ? estimate.text : batteryPercent
    TextMetrics {
        id: estimate
        font.family: Typefaces.soft
        font.pixelSize: root.textSize
        font.weight: Font.Medium
        text: root.batteryPercent + " · " + BatteryService.timeLabel
    }
    component SlotIcon: Text {
        color: Theme.surfaceVariantText
        font.family: Icons.family
        font.pixelSize: root.iconSize
    }

    Component {
        id: countdownSlot
        RowLayout {
            objectName: "rest-countdown"
            spacing: 4
            SlotIcon { text: Icons.timer; color: Theme.surfaceText }
            Text {
                text: CaptureService.countdownRemaining
                color: Theme.surfaceText
                font.family: Typefaces.numeral
                font.pixelSize: Math.round(root.textSize * 1.4)
                font.features: { "tnum": 1 }
            }
        }
    }

    Component {
        id: recordingSlot
        RowLayout {
            spacing: 5
            RecordingDot {
                active: true
                dotSize: Math.round(8 * Config.island.restIconScale)
                Layout.preferredWidth: dotSize
                Layout.preferredHeight: dotSize
            }
            SlotLabel { text: CaptureService.elapsedLabel; color: Theme.error }
        }
    }

    Component {
        id: mediaSlot
        // Level bars say "music is playing"; the title says what. The title
        // takes whatever room is left and elides, so the Island never grows.
        Row {
            id: media
            objectName: "rest-media"
            spacing: 6
            // Three level bars; transforms only, so the slot layout
            // never changes while they move.
            Row {
                id: bars
                objectName: "rest-media-bars"
                readonly property bool animate: root.enabled && root.motionVisible
                    && bars.visible && root.visible && MediaService.playing
                // The bars follow the real spectrum (low/mid/high band
                // averages from services/AudioSpectrum.qml), whose hold
                // lives on the island root above. The source already
                // smooths attack/release, so at rest this reads as a
                // calm meter rather than a fake bounce.
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                height: root.iconSize
                Repeater {
                    model: [0.55, 1, 0.7]
                    Rectangle {
                        id: bar
                        required property real modelData
                        required property int index
                        // Peak level in this bar's third of the spectrum,
                        // mapped across most of the bar's range. Peak,
                        // not average: averaging eight already-smoothed
                        // bands plus a narrow mapping moved these bars
                        // by ~1px — numerically live, visually frozen.
                        // Read inline so the binding tracks the levels
                        // array directly, every tick.
                        readonly property real level: {
                            if (!bars.animate) return modelData
                            const third = Math.max(1, Math.floor(AudioSpectrum.bands / 3))
                            const start = index * third
                            const end = Math.min(AudioSpectrum.bands, start + third)
                            let peak = 0
                            for (let i = start; i < end; i++)
                                peak = Math.max(peak, AudioSpectrum.levels[i] || 0)
                            return Math.min(1, 0.15 + 0.85 * peak)
                        }
                        width: 2.5
                        height: bars.height
                        radius: width / 2
                        color: Theme.surfaceText
                        transform: Scale {
                            origin.y: bar.height
                            yScale: bars.animate ? bar.level
                                : MediaService.playing ? bar.modelData : 0.3
                        }
                    }
                }
            }
            SlotLabel {
                objectName: "rest-media-title"
                anchors.verticalCenter: parent.verticalCenter
                readonly property real room: root.slotBudget - bars.width - media.spacing
                visible: room >= root.textSize * 3
                width: Math.min(implicitWidth, Math.max(0, room))
                text: MediaService.paused ? "Paused · " + MediaService.title
                    : MediaService.activePlayer?.trackTitle || MediaService.artist
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
    }

    Component {
        id: chargingSlot
        RowLayout {
            objectName: "rest-charging"
            spacing: 4
            SlotIcon { text: Icons.batteryCharging; color: Theme.success }
            SlotLabel { text: root.batteryText; color: BatteryService.levelColor }
        }
    }

    Component {
        id: batterySlot
        RowLayout {
            readonly property color tone: BatteryService.levelColor
            spacing: 4
            SlotIcon { text: Icons.batteryWarning; color: parent.tone }
            SlotLabel { text: root.batteryText; color: parent.tone }
        }
    }

    Component {
        id: weatherSlot
        RowLayout {
            objectName: "rest-weather"
            spacing: 4
            SlotIcon { text: root.rainSoon ? root.rainSoon.icon : WeatherService.icon }
            SlotLabel {
                text: root.rainSoon ? root.rainSoon.label + " " + root.rainSoon.time
                    : WeatherService.temperatureLabel
            }
        }
    }
}
