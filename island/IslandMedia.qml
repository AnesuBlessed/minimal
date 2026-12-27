import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell.Widgets
import "../components"
import "../core"
import "../services"

// The Island's track-change card: cover, a "Now playing · Player" line, the
// title and artist, and on the right the play state inside a thin progress
// ring. It is a glance; the controls live on the Media page.
Item {
    id: root
    MediaPositionWatch { active: root.visible && root.active }

    // The Island keeps all presentation items alive. Drop the image source
    // once the media presentation has faded out.
    property bool active: true
    // The cover's most vivid colour draws the progress ring.
    readonly property color accent: artPalette.ready ? artPalette.accent : Theme.surfaceText

    ArtworkPalette {
        id: artPalette
        source: root.active ? MediaService.artwork : ""
    }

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
        anchors.leftMargin: Theme.space2 + 2
        anchors.rightMargin: Theme.space4
        anchors.topMargin: Theme.space2 + 2
        anchors.bottomMargin: Theme.space2 + 2
        spacing: Theme.space3

        FrostedCard {
            Layout.preferredWidth: height
            Layout.fillHeight: true
            radiusOverride: Theme.radiusMedium + 2
            hoverable: false
            borderWidthOverride: islandArtwork.status === Image.Ready ? 0 : 1
            clipCard: true

            Image {
                id: islandArtwork
                anchors.fill: parent
                source: root.active ? MediaService.artwork : ""
                cache: false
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
            spacing: 1

            Kicker {
                objectName: "island-media-kicker"
                Layout.fillWidth: true
                size: Theme.textCaption - 2
                text: (MediaService.playing ? "Now playing" : MediaService.paused ? "Paused" : "Stopped")
                    + (MediaService.identity ? "  ·  " + MediaService.identity : "")
            }
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: MediaService.title
                color: Theme.surfaceText
                elide: Text.ElideRight
                maximumLineCount: 1
                font.family: Typefaces.softMedium
                font.pixelSize: Theme.textBody + 1
                font.weight: Font.Medium
            }
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: text.length > 0
                text: MediaService.artist !== MediaService.identity ? MediaService.artist : ""
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                maximumLineCount: 1
                font.family: Typefaces.soft
                font.pixelSize: Theme.textSmall
            }
        }

        // Play state inside a thin progress ring; time remaining below.
        ColumnLayout {
            Layout.alignment: Qt.AlignVCenter
            spacing: 2

            Item {
                id: state
                objectName: "island-media-progress"
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 34
                Layout.preferredHeight: 34
                readonly property real progress: MediaService.duration > 0
                    ? Math.max(0, Math.min(1, MediaService.progress)) : 0

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: Theme.track
                        strokeWidth: 2.5
                        PathAngleArc {
                            centerX: 17; centerY: 17
                            radiusX: 15.5; radiusY: 15.5
                            startAngle: 0; sweepAngle: 360
                        }
                    }
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: state.progress > 0.003 ? root.accent : "transparent"
                        strokeWidth: 2.5
                        capStyle: ShapePath.RoundCap
                        PathAngleArc {
                            centerX: 17; centerY: 17
                            radiusX: 15.5; radiusY: 15.5
                            startAngle: -90
                            sweepAngle: 359.9 * state.progress
                        }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: MediaService.playing ? 0 : 1
                    text: MediaService.playing ? Icons.pause
                        : MediaService.paused ? Icons.play : Icons.stop
                    color: Theme.surfaceText
                    font.family: Icons.family
                    font.pixelSize: 13
                }
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                visible: MediaService.duration > 0
                text: "-" + root.formatTime(Math.max(0,
                    MediaService.duration - MediaService.position))
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Theme.textCaption - 1
                font.features: { "tnum": 1 }
            }
        }
    }
}
