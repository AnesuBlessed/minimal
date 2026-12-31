import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

Item {
    id: root
    property var monitor
    // The live Settings preview is intentionally disabled but still visible.
    property bool artworkActive: true
    property real requestedItemSpacing: Config.island.hoverItemSpacing
    readonly property real edgePadding: Config.island.hoverEdgePadding
    readonly property var visibleOrder: Config.island.hoverItemOrder.filter(itemId =>
        itemId === "Media" ? MediaService.hoverVisible
        : itemId === "Network" ? NetworkService.available
        : itemId === "Bluetooth" ? BluetoothService.available
        : itemId === "Battery" ? BatteryService.available
        : itemId === "KeepAwake" ? IdleService.inhibited : true)
    readonly property int visibleItemCount: visibleOrder.length
    // Preserve the user's chosen baseline; only enlarge it when measured
    // content, spacing or padding actually needs more room.
    implicitWidth: Math.round(Math.max(
        contentRow.implicitWidth + edgePadding * 2,
        Config.island.hoverWidth + (requestedItemSpacing - 8)
            * Math.max(0, visibleItemCount - 1)
            + (edgePadding - Theme.space5) * 2))
    readonly property real naturalHeight: Math.max(Config.island.hoverHeight,
        contentRow.implicitHeight)
    readonly property real fitScale: Math.min(1,
        implicitWidth > 0 ? Math.max(0, width) / implicitWidth : 1,
        naturalHeight > 0 ? Math.max(0, height) / naturalHeight : 1)

    Item {
        id: fittedContent
        objectName: "hover-fitted-content"
        anchors.centerIn: parent
        width: Math.max(root.width, root.implicitWidth)
        height: Math.max(root.height, root.naturalHeight)
        scale: root.fitScale

        RowLayout {
            id: contentRow
            anchors.fill: parent
            anchors.leftMargin: root.edgePadding
            anchors.rightMargin: root.edgePadding
            spacing: root.requestedItemSpacing

            Repeater {
                model: Config.island.hoverItemOrder
                delegate: Item {
                    required property string modelData
                    readonly property bool edgeItem: modelData === root.visibleOrder[0]
                        || modelData === root.visibleOrder[root.visibleItemCount - 1]
                    implicitHeight: hoverItem.implicitHeight
                    Layout.preferredWidth: Math.max(hoverItem.implicitWidth,
                        hoverItem.minimumWidth)
                    Layout.minimumWidth: hoverItem.minimumWidth
                    Layout.maximumWidth: edgeItem ? Layout.preferredWidth
                        : Number.POSITIVE_INFINITY
                    Layout.fillWidth: !edgeItem
                    Layout.fillHeight: true
                    visible: hoverItem.available

                    IslandHoverItem {
                        id: hoverItem
                        anchors.centerIn: parent
                        width: Math.min(Math.max(implicitWidth, minimumWidth), parent.width)
                        height: parent.height
                        itemId: modelData
                        monitor: root.monitor
                        artworkActive: root.artworkActive
                    }
                }
            }
        }
    }
}
