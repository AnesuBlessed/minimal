import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

Item {
    id: root
    property string context: "rest"
    readonly property var definitions: context === "rest" ? [
        { id: "Weather", icon: Icons.cloud, label: "Weather" },
        { id: "PowerProfile", icon: Icons.zap, label: "Power" }
    ] : [
        { id: "Workspaces", icon: Icons.monitor, label: "Spaces" },
        { id: "Clock", icon: Icons.clock, label: "Clock" },
        { id: "Media", icon: Icons.music, label: "Media" },
        { id: "Audio", icon: Icons.volume, label: "Audio" },
        { id: "Network", icon: NetworkService.icon, label: "Network" },
        { id: "Bluetooth", icon: Icons.bluetooth, label: "Bluetooth" },
        { id: "KeepAwake", icon: Icons.coffee, label: "Awake" },
        { id: "Battery", icon: Icons.battery, label: "Battery" }
    ]
    readonly property var order: context === "rest"
        ? Config.island.restItemOrder : Config.island.hoverItemOrder
    implicitHeight: context === "rest" ? 177 : 216

    function definition(itemId): var {
        for (const candidate of definitions) {
            if (candidate.id === itemId)
                return candidate
        }
        return { id: itemId, icon: "•", label: itemId }
    }

    function place(itemId, targetIndex): void {
        const next = order.filter(candidate => candidate !== itemId)
        next.splice(Math.max(0, Math.min(targetIndex, next.length)), 0, itemId)
        SettingsStore.setIslandItemOrder(context, next)
    }

    function remove(itemId): void {
        SettingsStore.setIslandItemOrder(context,
            order.filter(candidate => candidate !== itemId))
    }

    function add(itemId): void {
        if (order.indexOf(itemId) < 0)
            SettingsStore.setIslandItemOrder(context, order.concat([itemId]))
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space2

        Text {
            visible: context !== "rest"
            text: "ISLAND SLOTS"
            color: Theme.surfaceVariantText
            font.family: Typefaces.headingSemiBold
            font.pixelSize: Config.island.expandedPixelSize(8, false)
            font.weight: Font.DemiBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.1
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 64
            spacing: Theme.space1

            Repeater {
                model: root.definitions.length
                delegate: DropArea {
                    id: slot
                    required property int index
                    readonly property string currentId:
                        index < root.order.length ? root.order[index] : ""
                    Layout.fillWidth: true
                    Layout.preferredHeight: 62
                    keys: ["minimal-island-item"]
                    onDropped: drop => {
                        if (drop.source?.itemId)
                            root.place(drop.source.itemId, index)
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.radiusSmall
                        color: slot.containsDrag
                            ? Theme.fillSelected
                            : Theme.fillSubtle
                        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                        border.color: slot.containsDrag ? Theme.primary
                            : Theme.hairline
                        Text {
                            anchors.centerIn: parent
                            visible: slot.currentId.length === 0
                            text: (slot.index + 1).toString()
                            color: Theme.surfaceVariantText
                            font.family: Typefaces.numeral
                            font.pixelSize: Config.island.expandedPixelSize(16, false)
                            font.capitalization: Font.AllUppercase
                            font.letterSpacing: 0.8
                        }
                    }

                    DragTile {
                        x: 0
                        y: 0
                        width: parent.width
                        height: parent.height
                        visible: slot.currentId.length > 0
                        itemId: slot.currentId
                        icon: root.definition(itemId).icon
                        label: root.definition(itemId).label
                        onClicked: root.remove(itemId)
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: "AVAILABLE ITEMS"
                color: Theme.surfaceVariantText
                font.family: Typefaces.headingSemiBold
                font.pixelSize: Config.island.expandedPixelSize(8, false)
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.1
            }
            Text {
                text: "Drag into a slot · click to add/remove"
                color: Theme.surfaceVariantText
                font.family: Typefaces.soft
                font.pixelSize: Config.island.expandedPixelSize(10, false)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 54
            spacing: Theme.space1
            Repeater {
                id: availableItems
                objectName: "available-items"
                // The default order uses every slot. Avoid a second set of
                // hidden tiles, drag handlers and text layouts below it.
                model: root.definitions.filter(item => !root.order.includes(item.id))
                delegate: DragTile {
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: 52
                    itemId: modelData.id
                    icon: modelData.icon
                    label: modelData.label
                    onClicked: root.add(itemId)
                }
            }
            Item {
                visible: availableItems.count === 0
                Layout.fillWidth: true
                Layout.preferredHeight: 52
                Text {
                    anchors.centerIn: parent
                    text: "All items are in the Island"
                    color: Theme.surfaceVariantText
                    font.family: Typefaces.soft
                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                }
            }
        }

        DropArea {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            keys: ["minimal-island-item"]
            onDropped: drop => {
                if (drop.source?.itemId)
                    root.remove(drop.source.itemId)
            }
            Rectangle {
                anchors.fill: parent
                radius: Theme.radiusSmall
                color: parent.containsDrag ? Qt.alpha(Theme.error, 0.16)
                    : "transparent"
                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                border.color: parent.containsDrag ? Theme.error
                    : Qt.alpha(Theme.outlineVariant, 0.4)
                Text {
                    anchors.centerIn: parent
                    text: "Drag here to remove from this phase"
                    color: parent.parent.containsDrag ? Theme.error
                        : Theme.surfaceVariantText
                    font.family: Typefaces.soft
                    font.pixelSize: Config.island.expandedPixelSize(9, false)
                }
            }
        }
    }

    component DragTile: Rectangle {
        id: tile
        required property string itemId
        property string icon: ""
        property string label: ""
        property real dragOriginX: 0
        property real dragOriginY: 0
        signal clicked()
        activeFocusOnTab: true
        implicitWidth: 56
        implicitHeight: 52
        radius: Theme.radiusSmall
        color: tileDrag.drag.active ? Theme.fillSelected
            : tileHover.hovered ? Theme.fillHover
            : Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: activeFocus ? Theme.primary
            : tileDrag.drag.active ? Theme.primary
            : Theme.hairline
        z: tileDrag.drag.active ? 100 : 1

        Drag.active: tileDrag.drag.active
        Drag.source: tile
        Drag.keys: ["minimal-island-item"]
        Drag.hotSpot.x: width / 2
        Drag.hotSpot.y: height / 2

        Keys.onSpacePressed: clicked()
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 0
            Text {
                Layout.alignment: Qt.AlignHCenter
                text: tile.icon
                color: Theme.surfaceText
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                text: tile.label
                color: tileDrag.drag.active ? Theme.surfaceText
                    : Theme.surfaceVariantText
                font.family: Typefaces.softMedium
                font.pixelSize: Config.island.expandedPixelSize(8, false)
                font.weight: Font.Medium
            }
        }
        HoverHandler { id: tileHover }
        MouseArea {
            id: tileDrag
            anchors.fill: parent
            drag.target: tile
            onPressed: {
                tile.forceActiveFocus()
                tile.dragOriginX = tile.x
                tile.dragOriginY = tile.y
            }
            onClicked: tile.clicked()
            onReleased: {
                tile.x = tile.dragOriginX
                tile.y = tile.dragOriginY
            }
        }
        Behavior on color { ColorAnimation { duration: Animations.fast } }
    }
}
