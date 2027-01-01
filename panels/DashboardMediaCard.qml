import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../components"
import "../core"
import "../services"

DashboardCard {
    id: root
    MediaPositionWatch { active: root.visible }

    signal pageRequested()

    readonly property bool hasArt: MediaService.available
        && MediaService.artwork.toString().length > 0
    readonly property string trackKey: MediaService.available
        ? MediaService.identity + "\n" + MediaService.title + "\n"
            + MediaService.artist + "\n" + MediaService.album : ""
    property string shownTitle: MediaService.available ? MediaService.title : ""
    property string shownArtist: MediaService.available ? MediaService.artist : ""
    property string shownAlbum: MediaService.available
        ? (MediaService.album || MediaService.identity) : ""
    property real metadataOpacity: 1
    accent: Theme.primary
    // The media controls manage pointer clicks themselves; keep the card
    // independently reachable by keyboard without overlaying another handler.
    interactive: false
    keyboardInteractive: true
    accessibleName: "Open media center"
    onActivated: root.pageRequested()
    function updateMetadata(): void {
        shownTitle = MediaService.available ? MediaService.title : ""
        shownArtist = MediaService.available ? MediaService.artist : ""
        shownAlbum = MediaService.available ? (MediaService.album || MediaService.identity) : ""
    }
    onTrackKeyChanged: {
        if (visible) {
            metadataTransition.restart()
        } else {
            metadataTransition.stop()
            metadataOpacity = 1
            updateMetadata()
        }
    }

    SequentialAnimation {
        id: metadataTransition
        NumberAnimation {
            target: root; property: "metadataOpacity"
            to: 0; duration: Animations.fast / 2
        }
        ScriptAction { script: root.updateMetadata() }
        NumberAnimation {
            target: root; property: "metadataOpacity"
            to: 1; duration: Animations.normal
        }
    }


    // The cover's colours (see components/ArtworkPalette.qml).
    readonly property color mediaAccent: artPalette.ready ? artPalette.accent : Theme.surfaceText
    ArtworkPalette {
        id: artPalette
        source: root.visible && root.hasArt ? MediaService.artwork : ""
        fallbackBase: Theme.surface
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

        // The cover's colours wash the card; MediaBackdrop clips itself.
        MediaBackdrop {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, root.radius - 1)
            artworkSource: MediaService.artwork
            active: root.visible && root.hasArt
            tint: artPalette.base
            glow: artPalette.ready ? artPalette.accent : "transparent"
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.pageRequested()
        }

        DashboardLabel {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Theme.space3
            visible: !MediaService.available
            text: "Media"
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
                font.pixelSize: Config.island.expandedPixelSize(16, false)
                font.weight: Font.DemiBold
            }
        }

        RowLayout {
            id: mediaRow
            visible: MediaService.available
            anchors.fill: parent
            anchors.margins: Theme.space3
            spacing: Theme.space3

            // Album art sits in a circle inside the music ring; a video
            // thumbnail keeps its 16:9 frame, which a circle would crop, and
            // has no ring. Never stretched to the card's height.
            Item {
                id: coverFrame
                objectName: "dashboard-media-cover"
                readonly property bool round: !artPalette.video
                readonly property real side: Math.max(72, Math.min(mediaRow.height,
                    root.width * 0.38, 172))
                readonly property real frameWidth: round ? side
                    : Math.max(side, Math.min(root.width * 0.42, side * 16 / 9))
                readonly property real coverSize: round ? Math.round(side * 0.66) : frameWidth
                Layout.preferredWidth: frameWidth
                Layout.preferredHeight: round ? side : Math.round(frameWidth * 9 / 16)
                Layout.alignment: Qt.AlignVCenter

                MediaRing {
                    anchors.fill: parent
                    visible: coverFrame.round && MediaService.available
                    coverSize: coverFrame.coverSize
                    accent: root.mediaAccent
                }

                ClippedArtwork {
                    anchors.centerIn: parent
                    visible: MediaService.available
                    width: coverFrame.round ? coverFrame.coverSize : parent.width
                    height: coverFrame.round ? coverFrame.coverSize : parent.height
                    radius: coverFrame.round ? width / 2 : Theme.radiusMedium
                    fillColor: Theme.fillSubtle
                    artworkSource: MediaService.artwork
                    active: root.visible && root.hasArt
                    fallbackIcon: Icons.music
                }
            }

            ColumnLayout {
                id: infoColumn
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Theme.space1

                DashboardLabel {
                    Layout.fillWidth: true
                    text: MediaService.playing ? (artPalette.video ? "Now watching" : "Now playing")
                        : "Paused"
                    trailing: MediaService.available ? MediaService.identity : ""
                }
                Item { Layout.fillHeight: true }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space1
                    opacity: root.metadataOpacity
                    Text {
                        Layout.fillWidth: true
                        text: root.shownTitle
                        color: Theme.surfaceText
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        wrapMode: Text.Wrap
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(18, false)
                        font.weight: Font.DemiBold
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.shownArtist
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall + 1, false)
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: MediaService.available && text.length > 0
                        text: root.shownAlbum
                        color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                    }
                }
                Item { Layout.fillHeight: true }
                // Elapsed and total time at the two ends of the track.
                RowLayout {
                    Layout.fillWidth: true
                    visible: MediaService.available && MediaService.duration > 0
                    spacing: Theme.space2
                    Text {
                        visible: MediaService.available && MediaService.duration > 0
                        text: root.formatPosition(MediaService.displayPosition)
                        color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        font.features: { "tnum": 1 }
                    }
                    LevelTrack {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 3
                        Layout.alignment: Qt.AlignVCenter
                        value: MediaService.progress
                        accent: root.mediaAccent
                    }
                    Text {
                        visible: MediaService.available && MediaService.duration > 0
                        text: root.formatPosition(MediaService.duration)
                        color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        font.features: { "tnum": 1 }
                    }
                }
                Item {
                    Layout.preferredHeight: MediaService.available ? 56 : 0
                }
            }
        }

        MediaTransport {
            accent: root.mediaAccent
            x: mediaRow.x + infoColumn.x + (infoColumn.width - width) / 2
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.space3 + 10
            visible: MediaService.available
        }
    }
}
