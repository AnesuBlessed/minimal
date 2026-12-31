import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

// Quick status tiles. Each tile does its most common thing in place:
//
//   Audio       tap mutes, scroll sets the volume
//   Brightness  scroll sets it (laptops; the tile only shows with a panel)
//   Network     tap opens the Control Center
//   Bluetooth   tap opens the Control Center
//   Alerts      tap silences / unsilences
//   Power       tap (or scroll) goes to the next power mode
//   Wallpaper   tap opens the picker (when there is room)
//
// The small arrow that appears on hover opens the full page. A tile that is
// switched on in a way worth noticing (connected, silenced, a non-default
// power mode) is tinted with the accent, as on a phone's quick settings;
// levels show as a thin bar along the bottom.
RowLayout {
    id: root

    signal pageRequested(string page)
    spacing: Theme.space2

    readonly property bool brightnessTile: BrightnessService.available
    readonly property var statuses: [
        { id: "audio", label: "Audio", value: AudioService.available
                ? (AudioService.muted ? "Muted" : AudioService.volumePercent + "%")
                : "Unavailable", icon: AudioService.muted ? Icons.volumeMute : Icons.volume,
            on: AudioService.available && !AudioService.muted, active: false,
            level: AudioService.available && !AudioService.muted
                ? AudioService.volumePercent / 100 : -1,
            hint: AudioService.muted ? "Tap to unmute · scroll for volume"
                : "Tap to mute · scroll for volume",
            page: "control-center", available: true },
        { id: "brightness", label: "Brightness", value: BrightnessService.percentage + "%",
            icon: BrightnessService.percentage < 40 ? Icons.sunMedium : Icons.sun,
            on: true, active: false, level: BrightnessService.percentage / 100,
            hint: "Scroll to change", page: "control-center", available: root.brightnessTile },
        { id: "network", label: "Network", value: NetworkService.available
                ? NetworkService.connectionName : "Unavailable",
            icon: NetworkService.icon, level: -1, hint: "Tap for networks",
            on: NetworkService.connected, active: NetworkService.connected,
            page: "control-center", available: true },
        { id: "bluetooth", label: "Bluetooth", value: BluetoothService.statusLabel,
            icon: BluetoothService.icon, level: -1, hint: "Tap for devices",
            on: BluetoothService.connected, active: BluetoothService.connected,
            page: "control-center", available: BluetoothService.available },
        // "Alerts" rather than "Do not disturb": the long label never fit.
        { id: "alerts", label: "Alerts", value: NotificationService.doNotDisturb ? "Silenced" : "On",
            icon: NotificationService.doNotDisturb ? Icons.moon : Icons.bell, level: -1,
            hint: NotificationService.doNotDisturb ? "Tap to allow alerts" : "Tap to silence",
            on: true, active: NotificationService.doNotDisturb,
            page: "notifications", available: true },
        { id: "power", label: "Power", value: PowerProfileService.profileName,
            icon: PowerProfileService.icon, level: PowerProfileService.visualLevel,
            hint: "Tap for the next mode",
            on: true, active: PowerProfileService.profileId !== "balanced",
            page: "control-center", available: PowerProfileService.available },
        // Six tiles fit: the wallpaper gives way to brightness on a laptop
        // with Bluetooth (Super + W still opens the picker).
        { id: "wallpaper", label: "Wallpaper", value: WallpaperService.currentName,
            icon: Icons.image, on: true, active: false, level: -1, hint: "Tap to choose",
            page: "wallpaper",
            available: !(root.brightnessTile && BluetoothService.available
                && PowerProfileService.available) }
    ]

    // The tile's own action; false when it only opens its page.
    function quickAction(id: string): bool {
        if (id === "audio" && AudioService.available) {
            AudioService.toggleMute()
            return true
        }
        if (id === "alerts") {
            NotificationService.toggleDoNotDisturb()
            return true
        }
        if (id === "power" && PowerProfileService.available) {
            PowerProfileService.cycleProfile()
            return true
        }
        return false
    }

    function openPage(page: string): void {
        if (page === "wallpaper")
            ShellActions.pickerOpenRequested()
        else
            root.pageRequested(page)
    }

    function scrollStep(id: string, steps: int): void {
        if (id === "audio")
            AudioService.adjustVolume(steps * 5)
        else if (id === "brightness")
            BrightnessService.setBrightness(BrightnessService.percentage + steps * 5)
        else if (id === "power" && steps !== 0)
            PowerProfileService.cycleProfile()
    }

    Repeater {
        // Keep the tiles, keyboard focus and partial wheel steps in place
        // when a volume, network or other status update replaces the array.
        model: root.statuses.length
        delegate: Rectangle {
            id: tile
            required property int index
            readonly property var modelData: root.statuses[index]
            visible: modelData.available
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMedium
            clip: true
            objectName: "quick-" + modelData.id
            readonly property bool active: modelData.active === true
            readonly property bool hot: quickHover.hovered || activeFocus
            readonly property bool hasPageButton:
                ["audio", "brightness", "alerts", "power"].indexOf(modelData.id) >= 0
            property bool pressedNow: false
            scale: pressedNow ? 0.97 : 1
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
                anchors.rightMargin: tile.hasPageButton && tile.hot ? 24 : Theme.space2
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
                // The value; on hover, what a tap or scroll does.
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: tile.hot && quickHover.hovered ? modelData.hint : modelData.value
                    color: tile.hot && quickHover.hovered ? Theme.surfaceVariantText : Theme.surfaceText
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(11, false)
                    font.weight: Font.Medium
                }
            }

            // Level (volume, brightness, power mode) along the bottom edge.
            Rectangle {
                visible: modelData.level >= 0
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.leftMargin: Theme.space2
                anchors.bottomMargin: 4
                width: Math.max(0, (parent.width - 2 * Theme.space2)
                    * Math.max(0, Math.min(1, modelData.level)))
                height: 2
                radius: 1
                color: tile.active ? Theme.primary : Qt.alpha(Theme.surfaceText, tile.hot ? 0.55 : 0.32)
                Behavior on width { NumberAnimation { duration: Animations.fast; easing.type: Easing.OutCubic } }
            }

            // Opens the full page, for tiles whose tap does something else.
            Rectangle {
                id: pageButton
                visible: tile.hasPageButton
                opacity: tile.hot ? 1 : 0
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.rightMargin: 4
                width: 20
                height: 20
                radius: 10
                color: pageArea.containsMouse ? Theme.fillSelected : "transparent"
                Text {
                    anchors.centerIn: parent
                    text: Icons.chevronDown
                    color: pageArea.containsMouse ? Theme.surfaceText : Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: 12
                }
                // A MouseArea takes the press, so the tile's own tap does
                // not run as well.
                MouseArea {
                    id: pageArea
                    anchors.fill: parent
                    anchors.margins: -4
                    enabled: tile.hasPageButton && tile.hot
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openPage(modelData.page)
                }
                Behavior on opacity { NumberAnimation { duration: Animations.fast } }
            }

            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: modelData.label + ": " + modelData.value
            Accessible.description: modelData.hint
            border.width: activeFocus || active || Config.island.expandedItemBordersEnabled ? 1 : 0
            function activate(): void {
                if (!root.quickAction(modelData.id))
                    root.openPage(modelData.page)
            }
            Keys.onReturnPressed: activate()
            Keys.onEnterPressed: activate()
            Keys.onSpacePressed: activate()
            // Keyboard: the arrows adjust what scrolling adjusts.
            Keys.onUpPressed: root.scrollStep(modelData.id, 1)
            Keys.onDownPressed: root.scrollStep(modelData.id, -1)
            HoverHandler { id: quickHover }
            TapHandler {
                onPressedChanged: tile.pressedNow = pressed
                onTapped: {
                    tile.forceActiveFocus()
                    tile.activate()
                }
            }
            WheelHandler {
                enabled: ["audio", "brightness", "power"].indexOf(modelData.id) >= 0
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                property real pending: 0
                onWheel: event => {
                    // One step per notch; touchpads add up small deltas.
                    pending += event.angleDelta.y / 120
                    const steps = pending > 0 ? Math.floor(pending) : Math.ceil(pending)
                    if (steps !== 0) {
                        pending -= steps
                        root.scrollStep(modelData.id, modelData.id === "power" ? Math.sign(steps) : steps)
                    }
                }
            }
            Behavior on color { ColorAnimation { duration: Animations.fast } }
            Behavior on border.color { ColorAnimation { duration: Animations.fast } }
            Behavior on scale { NumberAnimation { duration: Animations.press; easing.type: Animations.emphasizedEase } }
        }
    }
}
