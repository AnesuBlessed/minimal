import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

Item {
    id: root

    // Opening the center is the "seen" moment: the bell/chip clear here.
    onVisibleChanged: if (visible) NotificationService.markAllRead()
    Component.onCompleted: if (visible) NotificationService.markAllRead()

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space1

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space1

            ColumnLayout {
                spacing: 0

                Text {
                    text: "Notifications"
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
                    font.weight: Font.DemiBold
                }

                Text {
                    text: NotificationService.count === 1
                        ? "1 recent item" : NotificationService.count + " recent items"
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                visible: NotificationService.count > 0
                Layout.rightMargin: Theme.space2
                text: "Clear all"
                color: clearHover.hovered ? Theme.error : Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(10, false)
                font.weight: Font.Medium

                HoverHandler { id: clearHover }
                TapHandler { onTapped: NotificationService.clearHistory() }
            }

            Rectangle {
                Layout.preferredWidth: dndContent.implicitWidth + Theme.space3 * 2
                Layout.preferredHeight: 30
                radius: Theme.radiusSmall
                color: NotificationService.doNotDisturb ? Theme.fillSelected
                    : dndHover.hovered ? Theme.fillHover : "transparent"
                border.width: Config.island.expandedItemBordersEnabled && dndHover.hovered ? 1 : 0
                border.color: Qt.alpha(Theme.outlineVariant, 0.54)

                RowLayout {
                    id: dndContent
                    anchors.centerIn: parent
                    spacing: Theme.space1

                    Text {
                        text: NotificationService.doNotDisturb ? Icons.moon : Icons.bell
                        color: Theme.surfaceText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                        // Mirror the crescent moon so it faces right, tilted NE.
                        transform: [
                            Scale { xScale: NotificationService.doNotDisturb ? -1 : 1 },
                            Rotation { angle: NotificationService.doNotDisturb ? -18 : 0 }
                        ]
                    }

                    Text {
                        text: NotificationService.doNotDisturb ? "Do Not Disturb on" : "Do Not Disturb off"
                        // DND state is communicated by the bell; keep the label
                        // legible and stable across dark/light palettes.
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Config.island.expandedPixelSize(10, false)
                        font.weight: Font.Medium
                    }
                }

                HoverHandler { id: dndHover }
                TapHandler { onTapped: NotificationService.toggleDoNotDisturb() }
                Behavior on color { ColorAnimation { duration: Animations.fast } }
            }
        }

        ListView {
            id: historyList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: Theme.space1
            model: NotificationService.history

            delegate: NotificationCard {
                required property var modelData
                width: historyList.width
                entry: modelData
            }

            Text {
                anchors.centerIn: parent
                visible: NotificationService.count === 0
                text: NotificationService.doNotDisturb
                    ? "Quiet mode is active" : "All quiet"
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
            }
        }
    }
}
