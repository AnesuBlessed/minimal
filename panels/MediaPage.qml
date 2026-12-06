import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../components"
import "../core"
import "../services"

Item {
    id: root

    readonly property bool hasArt: MediaService.available
        && MediaService.artwork.toString().length > 0
    readonly property bool compact: width < 520 || height < 320
    readonly property string trackKey: MediaService.available
        ? MediaService.identity + "\n" + MediaService.title + "\n"
            + MediaService.artist + "\n" + MediaService.album : ""
    property string shownTitle: MediaService.title
    property string shownArtist: MediaService.artist
    property string shownAlbum: MediaService.album
    property real metadataOpacity: 1
    onTrackKeyChanged: metadataTransition.restart()

    SequentialAnimation {
        id: metadataTransition
        NumberAnimation {
            target: root; property: "metadataOpacity"
            to: 0; duration: Animations.fast / 2
        }
        ScriptAction { script: {
            root.shownTitle = MediaService.title
            root.shownArtist = MediaService.artist
            root.shownAlbum = MediaService.album
        } }
        NumberAnimation {
            target: root; property: "metadataOpacity"
            to: 1; duration: Animations.normal
        }
    }

    function formatPosition(seconds): string {
        if (!Number.isFinite(seconds) || seconds < 0)
            return "0:00"
        const minutes = Math.floor(seconds / 60)
        const remainder = Math.floor(seconds % 60)
        return minutes + ":" + (remainder < 10 ? "0" : "") + remainder
    }

    Item {
        anchors.fill: parent

        ClippingRectangle {
            anchors.fill: parent
            radius: Theme.radiusLarge
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline

            MediaBackdrop {
                anchors.fill: parent
                artworkSource: MediaService.artwork
                active: root.visible && root.hasArt
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: root.compact ? Theme.space3 : Theme.space5
            spacing: root.compact ? Theme.space2 : Theme.space3
            visible: MediaService.available

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                Text {
                    visible: MediaService.playerCount > 1
                    activeFocusOnTab: visible
                    Accessible.role: Accessible.Button
                    Accessible.name: "Switch media player"
                    Accessible.onPressAction: MediaService.selectNextPlayer()
                    Keys.onReturnPressed: MediaService.selectNextPlayer()
                    Keys.onEnterPressed: MediaService.selectNextPlayer()
                    Keys.onSpacePressed: MediaService.selectNextPlayer()
                    text: Icons.skipForward
                    color: nextPlayerHover.hovered || activeFocus ? Theme.surfaceText : Theme.surfaceVariantText
                    font.underline: activeFocus
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(16, true)
                    HoverHandler { id: nextPlayerHover }
                    TapHandler { onTapped: { parent.forceActiveFocus(); MediaService.selectNextPlayer() } }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: root.compact ? Theme.space3 : Theme.space5

                ClippingRectangle {
                    Layout.preferredWidth: Math.min(root.compact ? 148 : 230,
                        Math.max(105, root.width * 0.37))
                    Layout.preferredHeight: Math.min(width,
                        Math.max(105, root.height - 98))
                    Layout.alignment: Qt.AlignVCenter
                    radius: Theme.radiusLarge
                    color: Theme.fillHover
                    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                    border.color: Theme.hairline

                    MediaArtwork {
                        id: coverArtwork
                        anchors.fill: parent
                        artworkSource: MediaService.artwork
                        active: root.visible && root.hasArt
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: !coverArtwork.ready
                        text: Icons.music
                        color: Theme.surfaceVariantText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(44, true)
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: root.compact ? Theme.space1 : Theme.space2

                    Item { Layout.fillHeight: true }
                    Text {
                        Layout.fillWidth: true
                        text: root.shownTitle
                        opacity: root.metadataOpacity
                        color: Theme.surfaceText
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        wrapMode: Text.Wrap
                        font.family: Typefaces.softMedium
                        font.pixelSize: Config.island.expandedPixelSize(
                            root.compact ? 19 : 26, false)
                        font.weight: Font.Medium
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.shownArtist
                        opacity: root.metadataOpacity
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.softMedium
                        font.pixelSize: Config.island.expandedPixelSize(
                            root.compact ? 12 : 15, false)
                        font.weight: Font.Medium
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: text.length > 0
                        text: root.shownAlbum
                        opacity: root.metadataOpacity
                        color: Qt.alpha(Theme.surfaceVariantText, 0.84)
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                    }

                    Item { Layout.preferredHeight: Theme.space2 }
                    Item {
                        id: seekControl
                        Layout.fillWidth: true
                        Layout.preferredHeight: 18
                        activeFocusOnTab: MediaService.canSeek && MediaService.duration > 0
                        Accessible.role: Accessible.Slider
                        Accessible.name: "Playback position"
                        Accessible.description: root.formatPosition(MediaService.position)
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
                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            radius: Theme.radiusSmall
                            border.width: seekControl.activeFocus ? 1 : 0
                            border.color: Theme.primary
                        }
                        SliderTrack {
                            anchors.fill: parent
                            position: MediaService.progress
                            accent: Theme.surfaceText
                            hovered: seekHover.hovered && MediaService.canSeek
                            focused: seekControl.activeFocus
                            showKnob: seekHover.hovered && MediaService.canSeek
                        }
                        HoverHandler { id: seekHover }
                        TapHandler {
                            enabled: MediaService.canSeek
                            onTapped: eventPoint => {
                                seekControl.forceActiveFocus()
                                MediaService.seekTo(eventPoint.position.x / seekControl.width)
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            text: root.formatPosition(MediaService.position)
                            color: Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                            font.features: { "tnum": 1 }
                        }
                        Text {
                            text: root.formatPosition(MediaService.duration)
                            color: Theme.surfaceVariantText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                            font.features: { "tnum": 1 }
                        }
                    }
                    MediaTransport {
                        Layout.alignment: Qt.AlignHCenter
                    }
                    Item { Layout.fillHeight: true }
                }
            }

            Item {
                Layout.preferredWidth: Math.min(320,
                    Math.max(220, root.width * 0.44))
                Layout.preferredHeight: 36
                visible: AudioService.available && !root.compact

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.space3
                    anchors.rightMargin: Theme.space3
                    spacing: Theme.space2
                    Text {
                        text: AudioService.muted ? Icons.volumeMute : Icons.volume
                        color: AudioService.muted ? Theme.error
                            : Theme.surfaceVariantText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(16, true)
                        MouseArea {
                            anchors.fill: parent
                            onClicked: AudioService.toggleMute()
                        }
                    }
                    Item {
                        id: mediaVolume
                        property real dragLevel: 0
                        Layout.preferredWidth: 84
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
                                : AudioService.volume
                            accent: Theme.surfaceText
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
                        text: AudioService.muted ? "Off"
                            : AudioService.volumePercent + "%"
                        font.features: { "tnum": 1 }
                        color: AudioService.muted ? Theme.surfaceVariantText : Theme.surfaceText
                        font.family: Typefaces.softMedium
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        font.weight: Font.Medium
                    }
                    Text {
                        Layout.fillWidth: true
                        text: AudioService.outputName
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                    }
                }
            }
        }

        ColumnLayout {
            anchors.centerIn: parent
            width: Math.min(parent.width - Theme.space5 * 2, 360)
            visible: !MediaService.available
            spacing: Theme.space3
            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 84
                Layout.preferredHeight: 84
                radius: 42
                color: Theme.fillHover
                Text {
                    anchors.centerIn: parent
                    text: Icons.music
                    color: Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(36, true)
                }
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                text: "Nothing playing"
                color: Theme.surfaceText
                font.family: Typefaces.numeral
                font.pixelSize: Config.island.expandedPixelSize(28, false)
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 0.8
            }
            Text {
                Layout.fillWidth: true
                text: "Media controls will appear when an MPRIS player is active."
                color: Theme.surfaceVariantText
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                font.family: Typefaces.soft
                font.pixelSize: Config.island.expandedPixelSize(11, false)
            }
        }
    }
}
