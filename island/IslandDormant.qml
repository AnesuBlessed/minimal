import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

Item {
    id: root
    signal powerRequested()
    signal captureRequested()
    property bool powerHovered: false
    // The editor's first slot is left of the clock; the second is right.
    // Filter after assigning slots so an unavailable item does not move the
    // other item to the opposite side.
    function isActive(itemId: string): bool {
        return itemId !== "Weather"
            || (Config.weather.enabled && WeatherService.available)
    }
    readonly property var leftDisplayOrder: Config.island.restItemOrder
        .slice(0, 1).filter(root.isActive)
    readonly property var rightDisplayOrder: Config.island.restItemOrder
        .slice(1, 2).filter(root.isActive)
    onLeftDisplayOrderChanged: powerHovered = false
    onRightDisplayOrderChanged: powerHovered = false
    readonly property real horizontalPadding: Theme.space2
    // Each flank is sized by its own content (not a shared maximum), so the
    // whole cluster is centered and the outer gaps match on both sides.
    readonly property real naturalContentWidth: restClock.implicitWidth
        + leftItems.implicitWidth + rightItems.implicitWidth
        + (leftDisplayOrder.length > 0 ? Config.island.restItemSpacing : 0)
        + (rightDisplayOrder.length > 0 ? Config.island.restItemSpacing : 0)
    readonly property real availableContentWidth: Math.max(0,
        width - horizontalPadding * 2)
    readonly property real naturalContentHeight: Math.max(restClock.implicitHeight,
        leftItems.implicitHeight, rightItems.implicitHeight)
    // Keep tall glyphs inside the rounded body, even at maximum font scale.
    readonly property real availableContentHeight: Math.max(0, height - 4)
    readonly property real fitScale: Math.min(1,
        naturalContentWidth > 0 ? availableContentWidth / naturalContentWidth : 1,
        naturalContentHeight > 0 ? availableContentHeight / naturalContentHeight : 1)

    Item {
        id: fittedContent
        objectName: "rest-fitted-content"
        anchors.centerIn: parent
        width: root.naturalContentWidth
        height: parent.height
        scale: root.fitScale

        RowLayout {
            id: leftItems
            anchors.right: restClock.left
            anchors.rightMargin: root.leftDisplayOrder.length > 0 ? Config.island.restItemSpacing : 0
            anchors.verticalCenter: parent.verticalCenter
            spacing: Config.island.restItemSpacing

            Repeater {
                model: root.leftDisplayOrder
                delegate: IslandRestItem {
                    required property string modelData
                    itemId: modelData
                    Layout.preferredWidth: implicitWidth
                    Layout.preferredHeight: implicitHeight
                    onPowerHoveredChanged: if (itemId === "PowerProfile")
                        root.powerHovered = powerHovered
                    onPowerRequested: root.powerRequested()
                    onCaptureRequested: root.captureRequested()
                }
            }
        }

        IslandRestItem {
            id: restClock
            x: leftItems.implicitWidth
                + (root.leftDisplayOrder.length > 0 ? Config.island.restItemSpacing : 0)
            anchors.verticalCenter: parent.verticalCenter
            itemId: "Clock"
        }

        RowLayout {
            id: rightItems
            anchors.left: restClock.right
            anchors.leftMargin: root.rightDisplayOrder.length > 0 ? Config.island.restItemSpacing : 0
            anchors.verticalCenter: parent.verticalCenter
            spacing: Config.island.restItemSpacing

            Repeater {
                model: root.rightDisplayOrder
                delegate: IslandRestItem {
                    required property string modelData
                    itemId: modelData
                    Layout.preferredWidth: implicitWidth
                    Layout.preferredHeight: implicitHeight
                    onPowerHoveredChanged: if (itemId === "PowerProfile")
                        root.powerHovered = powerHovered
                    onPowerRequested: root.powerRequested()
                    onCaptureRequested: root.captureRequested()
                }
            }
        }
    }
}
