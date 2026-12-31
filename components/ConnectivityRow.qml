import QtQuick
import QtQuick.Layouts
import "../core"

Rectangle {
    id: root

    property string title: ""
    property string detail: ""
    property string icon: Icons.bluetooth
    property bool selected: false
    property bool available: true
    property bool busy: false
    property bool informationAvailable: false
    property bool secured: false
    property color accent: Theme.surfaceText

    signal activated()
    signal informationRequested()

    activeFocusOnTab: available
    Accessible.role: Accessible.Button
    Accessible.name: title
    Accessible.description: detail + (selected ? ". Active" : "") + (busy ? ". Busy" : "")
    Accessible.onPressAction: if (available) activated()
    border.width: activeFocus ? 1 : 0
    border.color: Theme.primary
    opacity: available ? 1 : 0.46
    radius: Theme.radiusSmall
    color: rowHover.hovered || activeFocus
        ? Theme.fillHover : "transparent"

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space2
        anchors.rightMargin: Theme.space1
        spacing: Theme.space2

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            RowLayout {
                anchors.fill: parent
                spacing: Theme.space2

                Item {
                    Layout.preferredWidth: 28
                    Layout.fillHeight: true

                    Text {
                        id: connectionIcon
                        anchors.centerIn: parent
                        text: root.busy ? Icons.spinner : root.icon
                        color: root.selected ? root.accent : Theme.surfaceVariantText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)

                        RotationAnimation on rotation {
                            id: busyAnimation
                            running: connectionIcon.visible && root.busy && !Config.appearance.reducedMotion
                            loops: Animation.Infinite
                            from: 0
                            to: 360
                            duration: 900
                            onStopped: connectionIcon.rotation = 0
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: root.title
                        color: Theme.surfaceText
                        elide: Text.ElideRight
                        font.family: Typefaces.softMedium
                        font.pixelSize: Config.island.expandedPixelSize(11, false)
                        font.weight: Font.Medium
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.detail
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(9, false)
                    }
                }
            }

            TapHandler {
                enabled: root.available
                onTapped: root.activated()
            }
        }

        Rectangle {
            visible: root.selected
            Layout.preferredWidth: 54
            Layout.preferredHeight: 20
            radius: height / 2
            color: Theme.fillSelected
            border.width: 1
            border.color: Theme.hairline
            Text {
                anchors.centerIn: parent
                text: "Active"
                color: Theme.surfaceText
                font.family: Typefaces.headingSemiBold
                font.weight: Font.DemiBold
                font.pixelSize: Config.island.expandedPixelSize(7, false)
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.1
            }
        }

        Rectangle {
            id: informationButton
            visible: root.informationAvailable || root.secured
            activeFocusOnTab: root.informationAvailable
            Accessible.role: Accessible.Button
            Accessible.name: "Information for " + root.title
            Accessible.onPressAction: if (root.informationAvailable) root.informationRequested()
            border.width: activeFocus ? 1 : 0
            border.color: Theme.primary
            Keys.onReturnPressed: if (root.informationAvailable) root.informationRequested()
            Keys.onEnterPressed: if (root.informationAvailable) root.informationRequested()
            Keys.onSpacePressed: if (root.informationAvailable) root.informationRequested()
            Layout.preferredWidth: 30
            Layout.preferredHeight: 30
            radius: Theme.radiusSmall
            color: root.informationAvailable && infoHover.hovered
                ? Theme.fillHover : "transparent"
            Text {
                anchors.centerIn: parent
                text: root.informationAvailable ? Icons.info : Icons.lock
                color: Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(13, true)
            }
            HoverHandler { id: infoHover; enabled: root.informationAvailable }
            TapHandler {
                enabled: root.informationAvailable
                onTapped: { informationButton.forceActiveFocus(); root.informationRequested() }
            }
        }

        Rectangle {
            Layout.preferredWidth: 30
            Layout.preferredHeight: 30
            radius: Theme.radiusSmall
            color: actionHover.hovered ? Theme.fillHover : "transparent"
            Text {
                anchors.centerIn: parent
                text: root.selected ? Icons.check : Icons.chevronRight
                color: root.selected ? root.accent : Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(13, true)
            }
            HoverHandler { id: actionHover; enabled: root.available }
            TapHandler {
                enabled: root.available
                onTapped: root.activated()
            }
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 38
        height: 1
        color: Theme.hairline
    }

    HoverHandler { id: rowHover; enabled: root.available }
    Keys.onPressed: event => {
        if (!root.available)
            return
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Space) {
            root.activated()
            event.accepted = true
        }
    }

    Behavior on color { ColorAnimation { duration: Animations.fast } }
}
