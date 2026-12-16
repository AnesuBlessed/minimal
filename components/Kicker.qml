import QtQuick
import "../core"

// Short section labels keep their original case and use tabular digits.
Text {
    id: root

    property real size: Theme.textCaption
    // Tracking is a fraction of the text size.
    property real tracking: 0.035
    readonly property real pixelSize: Config.island.expandedPixelSize(size, false)

    color: Theme.surfaceVariantText
    elide: Text.ElideRight
    font.family: Typefaces.headingSemiBold
    font.weight: Font.DemiBold
    font.pixelSize: pixelSize
    font.letterSpacing: pixelSize * tracking
    font.features: { "tnum": 1 }
}
