import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../components"
import "../core"
import "../services"

// Media, Quiet style. The page takes on the look of what is playing: the
// cover's colours wash the card (MediaBackdrop, tinted by ArtworkPalette)
// and its most vivid colour becomes the accent of the play button, the
// scrubber and the volume. A video thumbnail keeps its wide frame instead
// of being cropped square, and the page says "Now watching". The cover sits
// on the left on a soft shadow. On the right, top to
// bottom: the state and player, the title, artist and album, the scrubber
// with elapsed and remaining time, then one control row: transport on the
// left, volume on the right. The output device closes the column.
Item {
    id: root
    MediaPositionWatch { active: root.visible }

    readonly property bool hasArt: MediaService.available
        && MediaService.artwork.toString().length > 0
    readonly property bool compact: width < 520 || height < 320
    readonly property bool video: artPalette.video
    // The cover's colours; the theme's when there is no artwork.
    readonly property color accent: artPalette.ready ? artPalette.accent : Theme.surfaceText
    readonly property string trackKey: MediaService.available
        ? MediaService.identity + "\n" + MediaService.title + "\n"
            + MediaService.artist + "\n" + MediaService.album : ""
    property string shownTitle: MediaService.title
    property string shownArtist: MediaService.artist
    property string shownAlbum: MediaService.album
    property real metadataOpacity: 1
    onTrackKeyChanged: metadataTransition.restart()

    // The waveform strip under the track name listens to the same spectrum
    // the cover ring draws (services/AudioSpectrum.qml). It asks for levels
    // only while it can be seen and music is playing, so the generator's
    // timer stops when the page hides or the music pauses.
    readonly property bool spectrumLive: waveform.visible && MediaService.playing
    property bool spectrumHolding: false
    function updateSpectrumHold(): void {
        const want = spectrumLive
        if (want === spectrumHolding)
            return
        spectrumHolding = want
        if (want)
            AudioSpectrum.acquire()
        else
            AudioSpectrum.release()
    }
    onSpectrumLiveChanged: updateSpectrumHold()
    Component.onCompleted: updateSpectrumHold()
    Component.onDestruction: if (spectrumHolding) {
        spectrumHolding = false
        AudioSpectrum.release()
    }

    function px(size: real): int {
        return Config.island.expandedPixelSize(size, false)
    }

    SequentialAnimation {
        id: metadataTransition
        NumberAnimation {
            target: root; property: "metadataOpacity"
            to: 0; duration: Animations.fast / 2
            easing.type: Easing.OutCubic
        }
        ScriptAction { script: {
            root.shownTitle = MediaService.title
            root.shownArtist = MediaService.artist
            root.shownAlbum = MediaService.album
        } }
        NumberAnimation {
            target: root; property: "metadataOpacity"
            to: 1; duration: Animations.normal
            easing.type: Animations.emphasizedEase
        }
    }

    function formatPosition(seconds): string {
        if (!Number.isFinite(seconds) || seconds < 0)
            return "0:00"
        const minutes = Math.floor(seconds / 60)
        const remainder = Math.floor(seconds % 60)
        return minutes + ":" + (remainder < 10 ? "0" : "") + remainder
    }

    ArtworkPalette {
        id: artPalette
        source: root.visible && root.hasArt ? MediaService.artwork : ""
        fallbackBase: Theme.surface
    }

    Item {
        anchors.fill: parent

        // The cover's colours wash the page; MediaBackdrop clips itself.
        MediaBackdrop {
            anchors.fill: parent
            radius: Theme.radiusLarge
            fillColor: Theme.fillSubtle
            borderWidth: Config.island.expandedItemBordersEnabled ? 1 : 0
            artworkSource: MediaService.artwork
            active: root.visible && root.hasArt
            tint: artPalette.base
            glow: artPalette.ready ? artPalette.accent : "transparent"
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: root.compact ? Theme.space3 : Theme.space5
            spacing: root.compact ? Theme.space3 : Theme.space5
            visible: MediaService.available

            // Cover, on a soft two-layer shadow. Album art is a circle; a
            // video thumbnail keeps its 16:9 frame (wider, not taller),
            // which a circle would crop.
            Item {
                id: cover
                objectName: "media-cover"
                readonly property real side: Math.max(96, Math.min(root.compact ? 168 : 256,
                    root.width * 0.36, root.height - (root.compact ? Theme.space3 : Theme.space5) * 2))
                readonly property real frameWidth: root.video
                    ? Math.max(side, Math.min(root.width * (root.compact ? 0.38 : 0.40), side * 16 / 9))
                    : side
                Layout.preferredWidth: frameWidth
                Layout.preferredHeight: root.video ? Math.round(frameWidth * 9 / 16) : side
                Layout.alignment: Qt.AlignVCenter
                // Album art leaves room around it for the music ring.
                readonly property real inset: root.video ? 0 : Math.round(side * 0.13)

                Behavior on Layout.preferredWidth {
                    NumberAnimation { duration: Animations.large; easing.type: Animations.emphasizedEase }
                }
                Behavior on Layout.preferredHeight {
                    NumberAnimation { duration: Animations.large; easing.type: Animations.emphasizedEase }
                }

                MediaRing {
                    anchors.fill: parent
                    visible: !root.video
                    coverSize: cover.side - cover.inset * 2
                    accent: root.accent
                }

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: cover.inset - 2
                    anchors.topMargin: cover.inset + 4
                    anchors.bottomMargin: cover.inset - 10
                    radius: root.video ? Theme.radiusLarge + 4 : Math.min(width, height) / 2
                    color: Qt.rgba(0, 0, 0, Theme.dark ? 0.16 : 0.08)
                }
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: cover.inset
                    anchors.topMargin: cover.inset + 2
                    anchors.bottomMargin: cover.inset - 4
                    radius: root.video ? Theme.radiusLarge + 1 : Math.min(width, height) / 2
                    color: Qt.rgba(0, 0, 0, Theme.dark ? 0.22 : 0.10)
                }
                ClippedArtwork {
                    anchors.fill: parent
                    anchors.margins: cover.inset
                    radius: root.video ? Theme.radiusLarge : width / 2
                    fillColor: Theme.fillHover
                    borderWidth: Config.island.expandedItemBordersEnabled ? 1 : 0
                    artworkSource: MediaService.artwork
                    active: root.visible && root.hasArt
                    fallbackIcon: root.video ? Icons.video : Icons.music
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                spacing: root.compact ? Theme.space1 : Theme.space2

                // State and player.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    Rectangle {
                        Layout.preferredWidth: 6
                        Layout.preferredHeight: 6
                        radius: 3
                        color: !MediaService.playing ? Theme.surfaceVariantText
                            : artPalette.ready ? root.accent : Theme.success
                        Behavior on color { ColorAnimation { duration: Animations.large } }
                    }
                    Kicker {
                        objectName: "media-state"
                        text: MediaService.playing ? (root.video ? "Now watching" : "Now playing")
                            : MediaService.paused ? "Paused" : "Stopped"
                        color: Theme.surfaceText
                    }
                    Item { Layout.fillWidth: true }

                    // The player, and a switch when there are several.
                    Rectangle {
                        id: playerChip
                        objectName: "media-player"
                        readonly property bool switchable: MediaService.playerCount > 1
                        Layout.preferredHeight: 26
                        Layout.preferredWidth: playerRow.implicitWidth + Theme.space3 * 2
                        Layout.maximumWidth: 220
                        radius: height / 2
                        color: switchable && (playerHover.hovered || activeFocus)
                            ? Theme.fillSelected : switchable ? Theme.fillHover : "transparent"
                        border.width: activeFocus ? 1 : 0
                        border.color: Theme.primary
                        activeFocusOnTab: switchable
                        Accessible.role: switchable ? Accessible.Button : Accessible.StaticText
                        Accessible.name: switchable ? "Switch media player, now "
                            + MediaService.identity : MediaService.identity
                        Accessible.onPressAction: MediaService.selectNextPlayer()
                        Keys.onReturnPressed: MediaService.selectNextPlayer()
                        Keys.onEnterPressed: MediaService.selectNextPlayer()
                        Keys.onSpacePressed: MediaService.selectNextPlayer()

                        RowLayout {
                            id: playerRow
                            anchors.fill: parent
                            anchors.leftMargin: Theme.space3
                            anchors.rightMargin: Theme.space3
                            spacing: Theme.space1 + 2
                            Text {
                                Layout.fillWidth: true
                                text: MediaService.identity
                                color: Theme.surfaceVariantText
                                elide: Text.ElideRight
                                font.family: Typefaces.softMedium
                                font.pixelSize: root.px(Theme.textSmall)
                                font.weight: Font.Medium
                            }
                            Text {
                                visible: playerChip.switchable
                                // Other players waiting behind this one.
                                text: "+" + (MediaService.playerCount - 1)
                                color: Theme.surfaceVariantText
                                font.family: Typefaces.numeral
                                font.pixelSize: root.px(Theme.textSmall + 1)
                            }
                            Text {
                                visible: playerChip.switchable
                                text: Icons.chevronRight
                                color: Theme.surfaceText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(13, true)
                            }
                        }
                        HoverHandler {
                            id: playerHover
                            cursorShape: playerChip.switchable ? Qt.PointingHandCursor : Qt.ArrowCursor
                        }
                        TapHandler {
                            enabled: playerChip.switchable
                            onTapped: { playerChip.forceActiveFocus(); MediaService.selectNextPlayer() }
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                Text {
                    objectName: "media-title"
                    Layout.fillWidth: true
                    text: root.shownTitle
                    opacity: root.metadataOpacity
                    color: Theme.surfaceText
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    lineHeight: 0.92
                    font.family: Typefaces.softMedium
                    font.pixelSize: root.px(root.compact ? 19 : 28)
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    text: root.shownArtist
                    opacity: root.metadataOpacity
                    color: Qt.alpha(Theme.surfaceText, 0.78)
                    elide: Text.ElideRight
                    font.family: Typefaces.softMedium
                    font.pixelSize: root.px(root.compact ? 12 : 15)
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0 && !root.compact
                    text: root.shownAlbum
                    opacity: root.metadataOpacity
                    color: Qt.alpha(Theme.surfaceVariantText, 0.84)
                    elide: Text.ElideRight
                    font.family: Typefaces.soft
                    font.pixelSize: root.px(Theme.textCaption)
                }

                // The waveform: one bar per spectrum band, in the cover's
                // colour. It settles to a dotted line when paused.
                Item {
                    id: waveform
                    Layout.fillWidth: true
                    Layout.preferredHeight: 14
                    Layout.topMargin: Theme.space1
                    visible: MediaService.available && !root.compact
                    readonly property real step: width / AudioSpectrum.bands
                    Accessible.ignored: true

                    Repeater {
                        model: waveform.visible ? AudioSpectrum.bands : 0
                        delegate: Rectangle {
                            required property int index
                            readonly property real level: root.spectrumLive
                                ? (AudioSpectrum.levels[index] || 0) : 0
                            x: (index + 0.5) * waveform.step - width / 2
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(2, waveform.step - 3)
                            height: 3 + level * 11
                            radius: width / 2
                            color: Qt.alpha(root.accent, 0.35 + 0.5 * level)
                            // Glide between spectrum ticks (and settle to
                            // the dotted line on pause) instead of snapping
                            // to each new level at 20 Hz.
                            Behavior on height {
                                NumberAnimation {
                                    duration: Animations.fast
                                    easing.type: Easing.OutCubic
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                // Scrubber: elapsed, track, remaining.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2
                    visible: MediaService.duration > 0

                    Text {
                        Layout.preferredWidth: timeMetrics.width
                        text: root.formatPosition(MediaService.displayPosition)
                        color: Theme.surfaceVariantText
                        horizontalAlignment: Text.AlignRight
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
                        font.features: { "tnum": 1 }
                    }
                    Item {
                        id: seekControl
                        objectName: "media-seek"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 20
                        activeFocusOnTab: MediaService.canSeek && MediaService.duration > 0
                        Accessible.role: Accessible.Slider
                        Accessible.name: "Playback position"
                        Accessible.description: root.formatPosition(MediaService.displayPosition)
                            + " of " + root.formatPosition(MediaService.duration)
                        function seekBy(seconds: real): void {
                            if (MediaService.canSeek && MediaService.duration > 0)
                                MediaService.seekTo((MediaService.position + seconds) / MediaService.duration)
                        }
                        Accessible.onIncreaseAction: seekBy(5)
                        Accessible.onDecreaseAction: seekBy(-5)
                        Keys.onRightPressed: seekBy(5)
                        Keys.onLeftPressed: seekBy(-5)
                        // Qt's Keys attached type has no onHomePressed /
                        // onEndPressed signals (only the generic onPressed),
                        // so handle Home/End explicitly.
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Home) {
                                if (MediaService.canSeek) MediaService.seekTo(0)
                                event.accepted = true
                            } else if (event.key === Qt.Key_End) {
                                if (MediaService.canSeek) MediaService.seekTo(1)
                                event.accepted = true
                            }
                        }
                        SliderTrack {
                            anchors.fill: parent
                            position: MediaService.progress
                            accent: root.accent
                            hovered: seekHover.hovered && MediaService.canSeek
                            focused: seekControl.activeFocus
                            showKnob: (seekHover.hovered || seekControl.activeFocus)
                                && MediaService.canSeek
                        }
                        HoverHandler {
                            id: seekHover
                            cursorShape: MediaService.canSeek ? Qt.PointingHandCursor : Qt.ArrowCursor
                        }
                        TapHandler {
                            enabled: MediaService.canSeek
                            onTapped: eventPoint => {
                                seekControl.forceActiveFocus()
                                MediaService.seekTo(eventPoint.position.x / seekControl.width)
                            }
                        }
                    }
                    Text {
                        Layout.preferredWidth: timeMetrics.width
                        text: "-" + root.formatPosition(Math.max(0,
                            MediaService.duration - MediaService.displayPosition))
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
                        font.features: { "tnum": 1 }
                    }
                    TextMetrics {
                        id: timeMetrics
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
                        text: "-00:00"
                    }
                }

                // Transport on the left, volume on the right.
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: root.compact ? 0 : Theme.space1
                    spacing: Theme.space3

                    MediaTransport {
                        large: !root.compact
                        accent: root.accent
                    }
                    Item { Layout.fillWidth: true }

                    RowLayout {
                        objectName: "media-volume"
                        visible: AudioService.available
                        spacing: Theme.space2

                        Rectangle {
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            radius: width / 2
                            color: muteHover.hovered || activeFocus ? Theme.fillHover : "transparent"
                            border.width: activeFocus ? 1 : 0
                            border.color: Theme.primary
                            activeFocusOnTab: true
                            Accessible.role: Accessible.Button
                            Accessible.name: AudioService.muted ? "Unmute" : "Mute"
                            Accessible.onPressAction: AudioService.toggleMute()
                            Keys.onSpacePressed: AudioService.toggleMute()
                            Keys.onReturnPressed: AudioService.toggleMute()
                            Text {
                                anchors.centerIn: parent
                                text: AudioService.muted || AudioService.volume <= 0 ? Icons.volumeMute
                                    : AudioService.volume < 0.5 ? Icons.volumeLow : Icons.volume
                                color: AudioService.muted ? Theme.error : Theme.surfaceText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(16, true)
                            }
                            HoverHandler { id: muteHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler { onTapped: AudioService.toggleMute() }
                        }
                        Item {
                            id: mediaVolume
                            property real dragLevel: 0
                            visible: !root.compact
                            Layout.preferredWidth: Math.max(72, Math.min(120, root.width * 0.15))
                            Layout.preferredHeight: 22
                            function levelAt(x: real): real {
                                const inset = volumeTrack.knobSize / 2
                                return Math.max(0, Math.min(1,
                                    (x - inset) / Math.max(1, width - inset * 2)))
                            }
                            SliderTrack {
                                id: volumeTrack
                                anchors.fill: parent
                                position: volumeArea.pressed ? mediaVolume.dragLevel
                                    : AudioService.muted ? 0 : AudioService.volume
                                accent: root.accent
                                hovered: volumeArea.containsMouse
                                pressed: volumeArea.pressed
                                valueText: Math.round(position * 100) + "%"
                            }
                            // Preview while dragging; apply once on release.
                            MouseArea {
                                id: volumeArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onPressed: mouse => mediaVolume.dragLevel = mediaVolume.levelAt(mouse.x)
                                onPositionChanged: mouse => {
                                    if (pressed)
                                        mediaVolume.dragLevel = mediaVolume.levelAt(mouse.x)
                                }
                                onReleased: AudioService.setVolume(
                                    Math.round(mediaVolume.dragLevel * 100))
                            }
                        }
                        Text {
                            Layout.preferredWidth: volumeMetrics.width
                            text: AudioService.muted ? "Off"
                                : AudioService.volumePercent + "%"
                            font.features: { "tnum": 1 }
                            color: AudioService.muted ? Theme.surfaceVariantText : Theme.surfaceText
                            font.family: Typefaces.softMedium
                            font.pixelSize: root.px(Theme.textCaption)
                            font.weight: Font.Medium
                            TextMetrics {
                                id: volumeMetrics
                                font.family: Typefaces.softMedium
                                font.pixelSize: root.px(Theme.textCaption)
                                text: "100%"
                            }
                        }
                    }
                }

                // Output device.
                RowLayout {
                    Layout.fillWidth: true
                    visible: AudioService.available && !root.compact
                    spacing: Theme.space1 + 2
                    Text {
                        text: /head|ear|buds|pods/i.test(AudioService.outputName)
                            ? Icons.headphones : Icons.volume
                        color: Theme.surfaceVariantText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(12, true)
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "Playing on " + AudioService.outputName
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: root.px(Theme.textCaption)
                    }
                }
            }
        }

        ColumnLayout {
            anchors.centerIn: parent
            visible: !MediaService.available
            spacing: Theme.space2

            MediaEmptyArtwork { Layout.alignment: Qt.AlignHCenter }
            Text {
                Layout.alignment: Qt.AlignHCenter
                text: "Nothing playing"
                color: Theme.surfaceText
                font.family: Config.appearance.fontFamily
                font.pixelSize: root.px(19)
                font.weight: Font.DemiBold
            }
        }
    }
}
