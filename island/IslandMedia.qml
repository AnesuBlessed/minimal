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

    // A quiet tonal wash adds depth without another blurred artwork layer or
    // reducing contrast against unpredictable album colours.
    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusLarge
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.alpha(Theme.primary, Theme.dark ? 0.10 : 0.08) }
            GradientStop { position: 1; color: "transparent" }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space5
        anchors.rightMargin: Theme.space5
        anchors.topMargin: Theme.space2
        anchors.bottomMargin: Theme.space2
        spacing: Theme.space3

        Item {
            Layout.preferredWidth: 68
            Layout.preferredHeight: 68

            ClippingRectangle {
                anchors.fill: parent
                radius: Theme.radiusMedium
                color: Theme.primaryContainer

                Image {
                    id: islandArtwork
                    anchors.fill: parent
                    source: root.active ? MediaService.artwork : ""
                    sourceSize.width: 136
                    sourceSize.height: 136
                    visible: status === Image.Ready
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                }

                Text {
                    anchors.centerIn: parent
                    visible: islandArtwork.status !== Image.Ready
                    text: "󰎆"
                    color: Theme.primaryContainerText
                    font.family: Config.appearance.monoFontFamily
                    font.pixelSize: 28
                }

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusMedium
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.alpha(Theme.surfaceText, Theme.dark ? 0.14 : 0.10)
                }
            }

            // A small playback badge remains legible over both bright and
            // dark artwork and communicates paused state without animation.
            Rectangle {
                width: 22
                height: 22
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.rightMargin: -3
                anchors.bottomMargin: -3
                radius: width / 2
                color: Theme.primary
                border.width: 2
                border.color: Theme.surface
                Text {
                    anchors.centerIn: parent
                    text: MediaService.playing ? "󰐊"
                        : MediaService.paused ? "󰏤" : "󰓛"
                    color: Theme.primaryText
                    font.family: Config.appearance.monoFontFamily
                    font.pixelSize: 11
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.fillHeight: true
            spacing: 1

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space1

                Rectangle {
                    Layout.preferredWidth: 5
                    Layout.preferredHeight: 5
                    radius: 3
                    color: MediaService.playing ? Theme.primary : Theme.outline
                }
                Text {
                    text: MediaService.playing ? "NOW PLAYING"
                        : MediaService.paused ? "PAUSED" : "STOPPED"
                    color: MediaService.playing ? Theme.primary : Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    font.letterSpacing: 0.7
                }
                Item { Layout.fillWidth: true }
                Text {
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: Math.min(110, implicitWidth)
                    text: MediaService.identity
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: 10
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: MediaService.title
                color: Theme.surfaceText
                elide: Text.ElideRight
                maximumLineCount: 1
                font.family: Config.appearance.fontFamily
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: MediaService.artist
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                maximumLineCount: 1
                font.family: Config.appearance.fontFamily
                font.pixelSize: Theme.textSmall
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space2
                visible: MediaService.duration > 0

                LevelTrack {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 3
                    value: MediaService.progress
                    accent: Theme.primary
                }
                Text {
                    text: root.formatTime(MediaService.position) + " / "
                        + root.formatTime(MediaService.duration)
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.monoFontFamily
                    font.pixelSize: 10
                }
            }
        }
    }
}
