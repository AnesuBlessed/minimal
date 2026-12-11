import QtQuick
import "../core"

// Poster kicker: a small, widely tracked line of Montserrat capitals that
// labels a section or a reading ("THIS WEEK", "SUNRISE"). The text stays in
// sentence case in code and for screen readers; only the drawing is capitals.
Text {
    id: root

    property real size: Theme.textCaption - 1
    // Tracking as a fraction of the size; wide by default, as on posters.
    property real tracking: 0.14
    readonly property real pixelSize: Config.island.expandedPixelSize(size, false)

    color: Theme.surfaceVariantText
    elide: Text.ElideRight
    font.family: Typefaces.headingSemiBold
    font.weight: Font.DemiBold
    font.pixelSize: pixelSize
    font.capitalization: Font.AllUppercase
    font.letterSpacing: pixelSize * tracking
    font.features: { "tnum": 1 }
}
