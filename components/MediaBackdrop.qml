import QtQuick
import "../core"

// The playing media's cover, blurred, under a wash in the cover's own
// colour (`tint`, from ArtworkPalette) so the card takes on the look of
// the music or video. A soft `glow` of the accent rises from the left.
// Clips itself to `radius` so callers don't need a separate ClippingRectangle.
Rectangle {
    id: root

    property url artworkSource: ""
    property bool active: false
    property color tint: Theme.surface
    property color glow: "transparent"
    // Clip the backdrop to this radius (0 = no clipping, rectangular).
    property real radius: 0
    // Fill behind the backdrop; defaults to transparent so the host card
    // shows through. Set to Theme.fillSubtle for a standalone backdrop.
    property color fillColor: "transparent"
    // Optional border (0 = none).
    property int borderWidth: 0
    property color borderColor: Theme.hairline

    clip: root.radius > 0
    radius: root.radius
    color: root.fillColor
    border.width: root.borderWidth
    border.color: root.borderColor

    MediaArtwork {
        anchors.fill: parent
        artworkSource: root.artworkSource
        active: root.active
        atmospheric: true
        opacity: root.active ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Animations.normal } }
    }
    Rectangle {
        anchors.fill: parent
        visible: root.active
        color: Qt.alpha(root.tint, Theme.dark ? 0.62 : 0.70)
        Behavior on color { ColorAnimation { duration: Animations.large } }
    }
    Rectangle {
        anchors.fill: parent
        visible: root.active
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Qt.alpha(root.glow, 0.20) }
            GradientStop { position: 0.55; color: Qt.alpha(root.glow, 0.04) }
            GradientStop { position: 1; color: "transparent" }
        }
    }
    Rectangle {
        anchors.fill: parent
        visible: root.active
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.alpha(root.tint, 0.03) }
            GradientStop { position: 1; color: Qt.alpha(root.tint, 0.30) }
        }
    }
}
