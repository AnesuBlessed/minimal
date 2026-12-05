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
            accent: AudioService.muted ? Theme.error : Theme.primary,
            page: "control-center", available: true },
        { label: "Network", value: NetworkService.available
                ? NetworkService.connectionName : "Unavailable",
            icon: NetworkService.icon,
            accent: NetworkService.connected ? Theme.primary : Theme.error,
            page: "control-center", available: true },
        { label: "Bluetooth", value: BluetoothService.statusLabel,
            icon: BluetoothService.icon,
            accent: BluetoothService.connected ? Theme.primary
                : Theme.surfaceVariantText,
            page: "control-center", available: BluetoothService.available },
        { label: "Do Not Disturb", value: NotificationService.doNotDisturb ? "Active" : "Off",
            icon: NotificationService.doNotDisturb ? Icons.moon : Icons.bell,
            accent: NotificationService.doNotDisturb ? Theme.tertiary : Theme.primary,
            page: "notifications", available: true },
        { label: "Power", value: PowerProfileService.profileName,
            icon: PowerProfileService.icon,
            accent: PowerProfileService.profileId === "performance"
                ? Theme.warning : Theme.success,
            page: "control-center", available: PowerProfileService.available },
        { label: "Wallpaper", value: WallpaperService.currentName,
            icon: Icons.image, accent: Theme.tertiary,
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
            color: quickHover.hovered
                ? Theme.surfaceContainerHigh
                : Qt.alpha(Theme.surfaceContainerHigh, 0.48)
            border.color: activeFocus ? Theme.primary : quickHover.hovered
                ? Qt.alpha(modelData.accent, 0.48)
                : Qt.alpha(Theme.outlineVariant, 0.30)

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
                    color: modelData.accent
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(15, true)
                    // Mirror the crescent moon so it faces right, tilted NE.
                    transform: [
                        Scale { xScale: modelData.icon === Icons.moon ? -1 : 1 },
                        Rotation { angle: modelData.icon === Icons.moon ? -18 : 0 }
                    ]
                }
                Text {
                    Layout.fillWidth: true
                    text: modelData.label
                    elide: Text.ElideRight
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                    font.weight: Font.DemiBold
                }
                Item {
                    Layout.preferredWidth: 15
                    Layout.preferredHeight: 1
                }
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: modelData.value
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                }
            }

            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: modelData.label + ": " + modelData.value
            border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
            function activate(): void {
                if (modelData.page === "wallpaper")
                    Quickshell.execDetached([Quickshell.shellDir
                        + "/build/zenith-ctl", "toggle", "picker"])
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