import QtQuick
import QtQuick.Layouts
import Quickshell
import "../core"
import "../services"

// Six status tiles. A tile that is switched on in a way worth noticing
// (connected, silenced, a non-default power profile) is tinted with the
// accent, as on a phone's quick settings; the rest stay quiet.
RowLayout {
    id: root

    signal pageRequested(string page)
    spacing: Theme.space2

    readonly property var statuses: [
        { label: "Audio", value: AudioService.available
                ? (AudioService.muted ? "Muted" : AudioService.volumePercent + "%")
                : "Unavailable", icon: AudioService.muted ? Icons.volumeMute : Icons.volume,
            on: AudioService.available && !AudioService.muted, active: false,
            page: "control-center", available: true },
        { label: "Network", value: NetworkService.available
                ? NetworkService.connectionName : "Unavailable",
            icon: NetworkService.icon,
            on: NetworkService.connected, active: NetworkService.connected,
            page: "control-center", available: true },
        { label: "Bluetooth", value: BluetoothService.statusLabel,
            icon: BluetoothService.icon,
            on: BluetoothService.connected, active: BluetoothService.connected,
            page: "control-center", available: BluetoothService.available },
        // "Alerts" rather than "Do not disturb": the long label never fit.
        { label: "Alerts", value: NotificationService.doNotDisturb ? "Silenced" : "On",
            icon: NotificationService.doNotDisturb ? Icons.moon : Icons.bell,
            on: true, active: NotificationService.doNotDisturb,
            page: "notifications", available: true },
        { label: "Power", value: PowerProfileService.profileName,
            icon: PowerProfileService.icon,
            on: true, active: PowerProfileService.profileId !== "balanced",
            page: "control-center", available: PowerProfileService.available },
        { label: "Wallpaper", value: WallpaperService.currentName,
            icon: Icons.image, on: true, active: false,
            page: "wallpaper", available: true }
    ]

    Repeater {
        model: root.statuses
        delegate: Rectangle {
            id: tile
            required property var modelData
            visible: modelData.available
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMedium
            objectName: "quick-" + modelData.label.toLowerCase()
            readonly property bool active: modelData.active === true
            color: active
                ? Qt.alpha(Theme.primary, quickHover.hovered ? 0.24 : 0.16)
                : quickHover.hovered ? Theme.fillHover : Theme.fillSubtle
            border.color: activeFocus ? Theme.primary
                : active ? Qt.alpha(Theme.primary, 0.38) : Theme.hairline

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
                    color: tile.active ? Theme.primary
                        : modelData.on ? Theme.surfaceText
                        : Qt.alpha(Theme.surfaceVariantText, 0.62)
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(15, true)
                }
                Text {
                    Layout.fillWidth: true
                    text: modelData.label.toUpperCase()
                    elide: Text.ElideRight
                    color: tile.active ? Theme.primary : Theme.surfaceVariantText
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
            border.width: activeFocus || active || Config.island.expandedItemBordersEnabled ? 1 : 0
            function activate(): void {
                if (modelData.page === "wallpaper")
                    ShellActions.pickerOpenRequested()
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