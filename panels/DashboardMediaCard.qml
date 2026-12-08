import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../components"
import "../core"
import "../services"

DashboardCard {
    id: root

    signal pageRequested()

    readonly property bool hasArt: MediaService.available
        && MediaService.artwork.toString().length > 0
    readonly property string trackKey: MediaService.available
        ? MediaService.identity + "\n" + MediaService.title + "\n"
            + MediaService.artist + "\n" + MediaService.album : ""
    property string shownTitle: MediaService.available ? MediaService.title : "Nothing playing"
    property string shownArtist: MediaService.available ? MediaService.artist
        : "Playback will appear here"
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
    onTrackKeyChanged: metadataTransition.restart()

    SequentialAnimation {
        id: metadataTransition
        NumberAnimation {
            target: root; property: "metadataOpacity"
            to: 0; duration: Animations.fast / 2
        }
        ScriptAction { script: {
            root.shownTitle = MediaService.available ? MediaService.title : "Nothing playing"
            root.shownArtist = MediaService.available ? MediaService.artist
                : "Playback will appear here"
            root.shownAlbum = MediaService.available
                ? (MediaService.album || MediaService.identity) : ""
        } }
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

        ClippingRectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, root.radius - 1)
            color: "transparent"

            MediaBackdrop {
                anchors.fill: parent
                artworkSource: MediaService.artwork
                active: root.visible && root.hasArt
                tint: artPalette.base
                glow: artPalette.ready ? artPalette.accent : "transparent"
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.pageRequested()
        }

        RowLayout {
            id: mediaRow
            anchors.fill: parent
            anchors.margins: Theme.space3
            spacing: Theme.space3

            // Album art sits in a circle; a video thumbnail keeps its 16:9
            // frame, which a circle would crop. Never stretched to the
            // card's height.
            ClippingRectangle {
                id: coverFrame
                objectName: "dashboard-media-cover"
                readonly property real side: Math.max(64, Math.min(mediaRow.height,
                    root.width * 0.34, 156))
                readonly property real frameWidth: artPalette.video
                    ? Math.max(side, Math.min(root.width * 0.42, side * 16 / 9)) : side
                Layout.preferredWidth: frameWidth
                Layout.preferredHeight: artPalette.video ? Math.round(frameWidth * 9 / 16) : side
                Layout.alignment: Qt.AlignVCenter
                radius: artPalette.video ? Theme.radiusMedium : width / 2
                color: Theme.fillSubtle

                MediaArtwork {
                    id: coverArtwork
                    anchors.fill: parent
                    artworkSource: MediaService.artwork
                    active: root.visible && root.hasArt
                }
                Text {
                    anchors.centerIn: parent
                    visible: !coverArtwork.ready
                    text: MediaService.available ? Icons.music : Icons.disc
                    color: Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(28, true)
                }
            }

            ColumnLayout {
                id: infoColumn
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Theme.space1

                DashboardLabel {
                    Layout.fillWidth: true
                    text: !MediaService.available ? "Media"
                        : MediaService.playing ? (artPalette.video ? "Now watching" : "Now playing")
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
                    Text {
                        Layout.fillWidth: true
                        visible: MediaService.available && MediaService.duration > 0
                        text: root.formatPosition(MediaService.position) + " / "
                            + root.formatPosition(MediaService.duration)
                        color: Qt.alpha(Theme.surfaceVariantText, 0.8)
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                        font.features: { "tnum": 1 }
                    }
                }
                Item { Layout.fillHeight: true }
                LevelTrack {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 3
                    value: MediaService.progress
                    accent: root.mediaAccent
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
