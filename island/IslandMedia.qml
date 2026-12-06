import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../components"
import "../core"
import "../services"

Item {
    id: root

    // The Island keeps all presentation items alive. Drop the image source
    // once the media presentation has faded out.
    property bool active: true

    function formatTime(seconds: real): string {
        if (!Number.isFinite(seconds) || seconds < 0)
            return "0:00"
        const total = Math.floor(seconds)
        const minutes = Math.floor(total / 60)
        const remainder = total % 60
        return minutes + ":" + (remainder < 10 ? "0" : "") + remainder
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space3 - 2
        anchors.rightMargin: Theme.space4 + 2
        anchors.topMargin: Theme.space3 - 2
        anchors.bottomMargin: Theme.space3 - 2
        spacing: Theme.space3

        ClippingRectangle {
            Layout.preferredWidth: height
            Layout.fillHeight: true
            radius: Theme.radiusMedium
            color: Theme.fillSubtle
            border.width: islandArtwork.status === Image.Ready ? 0 : 1
            border.color: Theme.hairline

            Image {
                id: islandArtwork
                anchors.fill: parent
                source: root.active ? MediaService.artwork : ""
                sourceSize.width: 128
                sourceSize.height: 128
                visible: status === Image.Ready
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: true
            }

            Text {
                anchors.centerIn: parent
                visible: islandArtwork.status !== Image.Ready
                text: Icons.disc
                color: Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: 22
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignVCenter
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space2

                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: MediaService.title
                    color: Theme.surfaceText
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Theme.textBody
                    font.weight: Font.DemiBold
                }
                Text {
                    text: MediaService.playing ? Icons.play
                        : MediaService.paused ? Icons.pause : Icons.stop
                    color: MediaService.playing ? Theme.primary : Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: Theme.textSmall
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: MediaService.identity && MediaService.artist
                    ? MediaService.artist + "  ·  " + MediaService.identity
                    : MediaService.artist || MediaService.identity
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                maximumLineCount: 1
                font.family: Typefaces.soft
                font.pixelSize: Theme.textSmall
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 4
                spacing: Theme.space2
                visible: MediaService.duration > 0

                LevelTrack {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    implicitHeight: 3
                    value: MediaService.progress
                    accent: Theme.surfaceText
                }
                Text {
                    text: root.formatTime(MediaService.position) + " / "
                        + root.formatTime(MediaService.duration)
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Theme.textCaption
                    font.features: { "tnum": 1 }
                }
            }
        }
    }
}
