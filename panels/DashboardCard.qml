import QtQuick
import "../core"

// A dashboard card: a frosted surface with hover, keyboard focus and tap
// handling. Built on the shared FrostedCard primitive so every card in the
// dashboard strip shares one visual definition.
FrostedCard {
    id: root

    property color accent: Theme.primary
    property bool interactive: true
    property bool keyboardInteractive: interactive
    property string accessibleName: "Open dashboard card"
    signal activated()

    hoverable: root.interactive
    accent: root.accent

    activeFocusOnTab: keyboardInteractive && visible
    Accessible.role: Accessible.Button
    Accessible.name: accessibleName
    Accessible.ignored: !keyboardInteractive
    Keys.onReturnPressed: if (keyboardInteractive) root.activated()
    Keys.onEnterPressed: if (keyboardInteractive) root.activated()
    Keys.onSpacePressed: if (keyboardInteractive) root.activated()

    TapHandler {
        enabled: root.interactive
        onTapped: { root.forceActiveFocus(); root.activated() }
    }
}
