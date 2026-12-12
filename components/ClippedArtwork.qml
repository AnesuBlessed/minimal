import QtQuick
import Quickshell.Widgets
import "../core"
import "../services"

// Album/video artwork clipped to a rounded rectangle, with a fallback icon
// shown while the image is not yet ready. Replaces the ClippingRectangle +
// MediaArtwork + Text pattern that appeared in DashboardMediaCard and MediaPage.
ClippingRectangle {
    id: root

    property url artworkSource: ""
    property bool active: true
    // Fallback icon shown while the artwork is not ready.
    property string fallbackIcon: Icons.music
    property color fillColor: Theme.fillSubtle
    property int borderWidth: 0
    property color borderColor: Theme.hairline

    MediaArtwork {
        id: artwork
        anchors.fill: parent
        artworkSource: root.artworkSource
        active: root.active
    }
    Text {
        anchors.centerIn: parent
        visible: !artwork.ready
        text: root.fallbackIcon
        color: Theme.surfaceVariantText
        font.family: Icons.family
        font.pixelSize: Config.island.expandedPixelSize(28, true)
    }
}
