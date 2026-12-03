import QtQuick
import "../core"

Rectangle {
    id: root

    property color accent: Theme.primary
    property bool interactive: true
    property bool keyboardInteractive: interactive
    property string accessibleName: "Open dashboard card"
    signal activated()

    radius: Theme.radiusLarge
    color: cardHover.hovered && interactive
        ? Theme.surfaceContainerHigh
        : Qt.alpha(Theme.surfaceContainerHigh, 0.58)
    border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: activeFocus && keyboardInteractive ? Theme.primary
        : cardHover.hovered && interactive ? Qt.alpha(accent, 0.52)
        : Qt.alpha(Theme.outlineVariant, 0.36)
    activeFocusOnTab: keyboardInteractive && visible
    Accessible.role: Accessible.Button
    Accessible.name: accessibleName
    Accessible.ignored: !keyboardInteractive
    Keys.onReturnPressed: if (keyboardInteractive) root.activated()
    Keys.onEnterPressed: if (keyboardInteractive) root.activated()
    Keys.onSpacePressed: if (keyboardInteractive) root.activated()

    HoverHandler { id: cardHover; enabled: root.interactive }
    TapHandler {
        enabled: root.interactive
        onTapped: { root.forceActiveFocus(); root.activated() }
    }

    Behavior on color { ColorAnimation { duration: Animations.fast } }
    Behavior on border.color { ColorAnimation { duration: Animations.fast } }
}
