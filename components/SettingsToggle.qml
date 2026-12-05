import QtQuick
import "../core"

Rectangle {
    id: root

    property bool checked: false
    property bool available: true
    property string accessibleName: "Setting"
    signal toggled(bool checked)

    activeFocusOnTab: available
    Accessible.role: Accessible.CheckBox
    Accessible.name: accessibleName
    Accessible.checkable: true
    Accessible.checked: checked
    Accessible.description: available ? "Press space to toggle" : "Unavailable"
    Accessible.onPressAction: if (available) toggled(!checked)
    Accessible.onToggleAction: if (available) toggled(!checked)
    implicitWidth: 34
    implicitHeight: 20
    radius: height / 2
    opacity: available ? 1 : 0.38
    color: checked ? Theme.primary : Theme.track
    border.width: activeFocus ? 2 : 0
    border.color: Theme.surfaceText

    Keys.onSpacePressed: if (available) toggled(!checked)
    Keys.onReturnPressed: if (available) toggled(!checked)
    Keys.onEnterPressed: if (available) toggled(!checked)

    Rectangle {
        width: 14
        height: 14
        radius: 7
        y: 3
        x: root.checked ? root.width - width - 3 : 3
        color: root.checked ? Theme.primaryText : Theme.surfaceText

        Behavior on x {
            NumberAnimation {
                duration: Animations.fast
                easing.type: Animations.emphasizedEase
            }
        }
    }

    TapHandler {
        enabled: root.available
        onTapped: {
            root.forceActiveFocus()
            root.toggled(!root.checked)
        }
    }
    Behavior on color { ColorAnimation { duration: Animations.fast } }
}
