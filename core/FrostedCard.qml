import QtQuick
import "../core"

// A frosted card surface: the rounded rectangle that every panel, dashboard
// and notification card draws on. One definition replaces the same
// radius/color/border triple repeated across ~15 files.
//
//   Rectangle { radius: Theme.radiusMedium; color: Theme.fillSubtle;
//               border.width: ...; border.color: Theme.hairline }
//
// The hover, accent, border and clip properties are wired here so
// consumers only set what they need.
Rectangle {
    id: root

    // Accent colour for hover or active states; defaults to the theme primary.
    property color accent: Theme.primary
    // Whether the card responds to pointer hover (fill changes to fillHover).
    property bool hoverable: true
    // Whether the themed border is drawn (Config.island.expandedItemBordersEnabled).
    property bool borderEnabled: Config.island.expandedItemBordersEnabled
    // Border width override for cases where the width is dynamic (e.g. 0 when
    // an image is ready, 1 when it is not). Defaults to borderEnabled ? 1 : 0.
    property int borderWidthOverride: -1
    // Optional critical/error accent: tints the fill and border.
    property bool critical: false
    // Clip children to the rounded rectangle (icon containers need this).
    property bool clipCard: false
    // Override the radius; defaults to Theme.radiusMedium.
    property real radiusOverride: -1

    radius: root.radiusOverride >= 0 ? root.radiusOverride : Theme.radiusMedium
    clip: root.clipCard
    color: root.critical ? Qt.alpha(Theme.error, 0.14)
        : (cardHover.hovered && root.hoverable ? Theme.fillHover : Theme.fillSubtle)
    border.width: root.borderWidthOverride >= 0 ? root.borderWidthOverride
        : (root.borderEnabled ? 1 : 0)
    border.color: root.critical ? Qt.alpha(Theme.error, 0.35) : Theme.hairline

    HoverHandler { id: cardHover; enabled: root.hoverable }

    readonly property bool hovered: cardHover.hovered

    // Animate the fill and border on hover for a smooth feel.
    Behavior on color { ColorAnimation { duration: Animations.fast } }
    Behavior on border.color { ColorAnimation { duration: Animations.fast } }
}
