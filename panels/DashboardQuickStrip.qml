import QtQuick
import QtQuick.Layouts
import Quickshell
import "../core"
import "../services"

RowLayout {
    id: root

    signal pageRequested(string page)
    spacing: Theme.space2

    readonly property var statuses: [
        { label: "Audio", value: AudioService.available
                ? (AudioService.muted ? "Muted" : AudioService.volumePercent + "%")
                : "Unavailable", icon: AudioService.muted ? Icons.volumeMute : Icons.volume,
            on: AudioService.available && !AudioService.muted,
            page: "control-center", available: true },
        { label: "Network", value: NetworkService.available
                ? NetworkService.connectionName : "Unavailable",
            icon: NetworkService.icon,
            on: NetworkService.connected,
            page: "control-center", available: true },
        { label: "Bluetooth", value: BluetoothService.statusLabel,
            icon: BluetoothService.icon,
            on: BluetoothService.connected,
            page: "control-center", available: BluetoothService.available },
        { label: "Do Not Disturb", value: NotificationService.doNotDisturb ? "Active" : "Off",
            icon: NotificationService.doNotDisturb ? Icons.moon : Icons.bell,
            on: true,
            page: "notifications", available: true },
        { label: "Power", value: PowerProfileService.profileName,
            icon: PowerProfileService.icon,
            on: true,
            page: "control-center", available: PowerProfileService.available },
        { label: "Wallpaper", value: WallpaperService.currentName,
            icon: Icons.image, on: true,
            page: "wallpaper", available: true }
    ]

    Repeater {
        model: root.statuses
        delegate: Rectangle {
            required property var modelData
            visible: modelData.available
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMedium
            // Near-monochrome: state reads from brightness, not colour.
            color: quickHover.hovered ? Theme.fillHover : Theme.fillSubtle
            border.color: activeFocus ? Theme.primary : Theme.hairline

            GridLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Theme.space2
                anchors.rightMargin: Theme.space2
                columns: 2
                rows: 2
                columnSpacing: Theme.space1
                rowSpacing: 0
                Text {
                    Layout.rowSpan: 1
                    Layout.alignment: Qt.AlignVCenter
                    text: modelData.icon
                    color: modelData.on ? Theme.surfaceText
                        : Qt.alpha(Theme.surfaceVariantText, 0.62)
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(15, true)
                }
                Text {
                    Layout.fillWidth: true
                    text: modelData.label.toUpperCase()
                    elide: Text.ElideRight
                    color: Theme.surfaceVariantText
                    font.family: Typefaces.headingSemiBold
                    font.weight: Font.DemiBold
                    font.pixelSize: Config.island.expandedPixelSize(8, false)
                    font.letterSpacing: 1.1
                }
                Item {
                    Layout.preferredWidth: 15
                    Layout.preferredHeight: 1
                }
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: modelData.value
                    color: Theme.surfaceText
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(11, false)
                    font.weight: Font.Medium
                }
            }

            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: modelData.label + ": " + modelData.value
            border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
            function activate(): void {
                if (modelData.page === "wallpaper")
                    Quickshell.execDetached([Quickshell.shellDir
                        + "/build/minimal-ctl", "toggle", "picker"])
                else
                    root.pageRequested(modelData.page)
            }
            Keys.onReturnPressed: activate()
            Keys.onEnterPressed: activate()
            Keys.onSpacePressed: activate()
            HoverHandler { id: quickHover }
            TapHandler { onTapped: { parent.forceActiveFocus(); parent.activate() } }
            Behavior on color { ColorAnimation { duration: Animations.fast } }
            Behavior on border.color { ColorAnimation { duration: Animations.fast } }
        }
    }
}