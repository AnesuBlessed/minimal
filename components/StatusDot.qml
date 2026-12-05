import QtQuick
import "../core"

// Workspace marker: a short bar for the active workspace, small dots for the
// rest. Occupied workspaces are brighter than empty ones.
Rectangle {
    property bool active: false
    property bool occupied: false
    property bool urgent: false

    implicitWidth: active ? 14 : 5
    implicitHeight: 5
    radius: height / 2
    color: urgent ? Theme.error : active ? Theme.primary
        : occupied ? Qt.alpha(Theme.surfaceText, 0.62)
        : Qt.alpha(Theme.surfaceVariantText, 0.28)

    Behavior on implicitWidth {
        NumberAnimation { duration: Animations.fast; easing.type: Animations.emphasizedEase }
    }
    Behavior on color { ColorAnimation { duration: Animations.fast } }
}
