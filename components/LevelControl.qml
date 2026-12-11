import QtQuick
import QtQuick.Layouts
import "../core"

Rectangle {
    id: root

    property string title: ""
    property string detail: ""
    property string icon: ""
    property real level: 0
    property bool available: true
    property bool actionActive: false
    property color accent: Theme.surfaceText
    property bool expandable: false
    property bool expanded: false
    property real previewLevel: level
    property bool dragging: false
    property bool awaitingLevelConfirmation: false
    readonly property real displayedLevel: dragging || awaitingLevelConfirmation
        ? previewLevel
        : Math.max(0, Math.min(1, level))

    signal levelRequested(real level)
    signal actionRequested()
    signal detailsRequested()

    onLevelChanged: {
        if (!dragging && awaitingLevelConfirmation
                && Math.abs(level - previewLevel) <= 0.015) {
            awaitingLevelConfirmation = false
            levelConfirmationTimeout.stop()
        }
        if (!dragging && !awaitingLevelConfirmation)
            previewLevel = level
    }

    Timer {
        id: levelConfirmationTimeout
        interval: Config.controlCenter.levelConfirmationTimeout
        onTriggered: root.awaitingLevelConfirmation = false
    }

    activeFocusOnTab: available
    opacity: available ? 1 : 0.42
    radius: Theme.radiusMedium
    color: Theme.fillSubtle
    border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: activeFocus ? Theme.primary : Theme.hairline

    RowLayout {
        anchors.fill: parent
        anchors.margins: Theme.space2
        spacing: Theme.space2

        Rectangle {
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
            radius: width / 2
            // Muted reads as dimmed, not as an error.
            color: actionHover.hovered ? Theme.fillSelected : Theme.fillHover
            opacity: root.actionActive ? 0.62 : 1

            Text {
                anchors.centerIn: parent
                text: root.icon
                color: root.actionActive ? Theme.surfaceVariantText : Theme.surfaceText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
            }

            HoverHandler { id: actionHover; enabled: root.available }
            TapHandler {
                enabled: root.available
                onTapped: root.actionRequested()
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Theme.space1

            RowLayout {
                id: headerRow
                Layout.fillWidth: true
                spacing: Theme.space1

                ColumnLayout {
                    id: titleColumn
                    Layout.fillWidth: true
                    spacing: 0
                    Text {
                        Layout.fillWidth: true
                        text: root.title
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.headingSemiBold
                        font.weight: Font.DemiBold
                        font.pixelSize: Config.island.expandedPixelSize(9, false)
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.1
                    }
                    // The device name doubles as the device picker: a
                    // chevron right after it says "tap to choose".
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 3
                        Text {
                            objectName: "level-control-detail"
                            Layout.maximumWidth: Math.max(0, titleColumn.width
                                - (root.expandable ? 16 : 0))
                            text: root.detail
                            color: Theme.surfaceText
                            elide: Text.ElideRight
                            font.family: Typefaces.soft
                            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption + 1, false)
                            font.underline: root.expandable && headerHover.hovered
                        }
                        Text {
                            objectName: "level-control-chooser"
                            visible: root.expandable
                            text: Icons.chevronDown
                            color: root.expanded || headerHover.hovered
                                ? Theme.surfaceText : Theme.surfaceVariantText
                            rotation: root.expanded ? 180 : 0
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(11, true)

                            Behavior on rotation {
                                NumberAnimation {
                                    duration: Animations.normal
                                    easing.type: Animations.emphasizedEase
                                }
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }
                }

                Text {
                    // Poster figure: the level is the reading, so it is the big type.
                    text: Math.round(root.displayedLevel * 100) + "%"
                    color: Theme.surfaceText
                    font.family: Typefaces.numeral
                    font.pixelSize: Config.island.expandedPixelSize(20, false)
                    font.letterSpacing: 0.4
                    font.features: { "tnum": 1 }
                }
                HoverHandler {
                    id: headerHover
                    enabled: root.available && root.expandable
                    cursorShape: Qt.PointingHandCursor
                }
                TapHandler {
                    enabled: root.available && root.expandable
                    onTapped: root.detailsRequested()
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 24

                SliderTrack {
                    id: levelTrack
                    anchors.fill: parent
                    position: root.displayedLevel
                    accent: root.accent
                    hovered: levelHover.hovered
                    pressed: root.dragging
                    focused: root.activeFocus && !root.dragging
                    valueText: Math.round(root.displayedLevel * 100) + "%"
                }

                HoverHandler { id: levelHover; enabled: root.available }

                MouseArea {
                    anchors.fill: parent
                    enabled: root.available
                    cursorShape: Qt.PointingHandCursor

                    function updatePreview(mouseX) {
                        const inset = levelTrack.knobSize / 2
                        root.previewLevel = Math.max(0, Math.min(1,
                            (mouseX - inset) / Math.max(1, width - inset * 2)))
                    }

                    onPressed: mouse => {
                        levelConfirmationTimeout.stop()
                        root.awaitingLevelConfirmation = false
                        root.dragging = true
                        updatePreview(mouse.x)
                    }
                    onPositionChanged: mouse => {
                        if (pressed)
                            updatePreview(mouse.x)
                    }
                    onReleased: mouse => {
                        updatePreview(mouse.x)
                        root.awaitingLevelConfirmation = true
                        root.dragging = false
                        levelConfirmationTimeout.restart()
                        root.levelRequested(root.previewLevel)
                    }
                    onCanceled: {
                        levelConfirmationTimeout.stop()
                        root.dragging = false
                        root.awaitingLevelConfirmation = false
                        root.previewLevel = root.level
                    }
                }
            }
        }
    }

    Keys.onPressed: event => {
        if (!root.available)
            return
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Down) {
            root.levelRequested(Math.max(0, root.level - 0.05))
            event.accepted = true
        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Up) {
            root.levelRequested(Math.min(1, root.level + 0.05))
            event.accepted = true
        } else if (event.key === Qt.Key_Space) {
            root.actionRequested()
            event.accepted = true
        }
    }

    Behavior on border.color { ColorAnimation { duration: Animations.fast } }
}
