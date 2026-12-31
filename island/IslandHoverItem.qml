import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../components"
import "../core"
import "../services"

Item {
    id: root
    required property string itemId
    required property bool artworkActive
    objectName: "hover-item-" + itemId
    property var monitor
    readonly property bool available: itemId === "Media" ? MediaService.hoverVisible
        : itemId === "Network" ? NetworkService.available
        : itemId === "Bluetooth" ? BluetoothService.available
        : itemId === "Battery" ? BatteryService.available
        // Keep awake is a state, not a control: only show it while it is on.
        : itemId === "KeepAwake" ? IdleService.inhibited : true
    readonly property real preferredWidth: itemId === "Workspaces" ? Math.round(54 * Math.max(1,
            Config.island.hoverIconScale))
        : itemId === "Clock" ? Math.round(74 * Math.max(1,
            Config.island.hoverTextScale))
        : itemId === "Media" ? Math.round(90 * Math.max(1,
            Config.island.hoverTextScale))
        : itemId === "Battery" ? Math.round(44 * Config.island.hoverContentScale)
        : Math.round(22 * Config.island.hoverContentScale)
    implicitWidth: Math.max(preferredWidth, contentLoader.item?.implicitWidth ?? 0)
    readonly property real baselineMinimumWidth: itemId === "Workspaces"
        ? Math.round(56 * Config.island.hoverIconScale)
        : itemId === "Clock"
            ? Math.round(72 * Config.island.hoverTextScale)
        : itemId === "Media"
            ? Math.round(94 * Config.island.hoverContentScale)
        : itemId === "Battery"
            ? Math.round(40 * Config.island.hoverContentScale)
        : Math.round(20 * Config.island.hoverContentScale)
    readonly property real minimumWidth: Math.max(baselineMinimumWidth,
        contentLoader.item?.implicitWidth ?? 0)
    implicitHeight: Math.max(Config.island.hoverHeight,
        (contentLoader.item?.implicitHeight ?? 0) + 4)
    visible: available

    Loader {
        id: contentLoader
        // Preserve the other slots and their measured widths on hotplug.
        // Only the unavailable slot drops its bindings and visual children.
        active: root.available
        anchors.fill: parent
        sourceComponent: root.itemId === "Workspaces" ? workspacesComponent
            : root.itemId === "Clock" ? clockComponent
            : root.itemId === "Media" ? mediaComponent
            : root.itemId === "Audio" ? audioComponent
            : root.itemId === "Network" ? networkComponent
            : root.itemId === "Bluetooth" ? bluetoothComponent
            : root.itemId === "KeepAwake" ? keepAwakeComponent
            : root.itemId === "Battery" ? batteryComponent : null
    }

    Component {
        id: workspacesComponent
        Item {
            implicitWidth: workspaceRow.implicitWidth
            implicitHeight: workspaceRow.implicitHeight
            RowLayout {
                id: workspaceRow
                anchors.centerIn: parent
                spacing: Theme.space1
                Repeater {
                    model: 5
                    StatusDot {
                        active: root.monitor?.activeWorkspace?.id === index + 1
                        occupied: HyprlandService.occupiedWorkspaces.some(
                            workspace => workspace.id === index + 1)
                        urgent: HyprlandService.urgentWorkspaces.some(
                            workspace => workspace.id === index + 1)
                    }
                }
            }
        }
    }

    Component {
        id: clockComponent
        Item {
            implicitWidth: clockColumn.implicitWidth
            implicitHeight: clockColumn.implicitHeight
            ColumnLayout {
                id: clockColumn
                anchors.centerIn: parent
                spacing: 0
                // Poster clock: Bebas figures over a Montserrat date kicker.
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: ShellState.time
                    color: Theme.surfaceText
                    font.family: Typefaces.numeral
                    font.pixelSize: Math.round(20 * Config.island.hoverTextScale)
                    font.letterSpacing: 0.6
                    lineHeightMode: Text.ProportionalHeight
                    lineHeight: 0.9
                }
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: ShellState.dateLabel.toUpperCase()
                    color: Theme.surfaceVariantText
                    font.family: Typefaces.headingSemiBold
                    font.weight: Font.DemiBold
                    font.pixelSize: Math.round(7 * Config.island.hoverTextScale)
                    font.letterSpacing: 1.2
                }
            }
        }
    }

    Component {
        id: mediaComponent
        Item {
            implicitHeight: Math.max(mediaArtwork.Layout.preferredHeight, mediaText.implicitHeight) + 4
            RowLayout {
                anchors.fill: parent
                spacing: Theme.space2
                Item {
                    id: mediaArtwork
                    Layout.preferredWidth: Math.round(28
                        * Config.island.hoverIconScale)
                    Layout.preferredHeight: Layout.preferredWidth
                    FrostedCard {
                        anchors.fill: parent
                        hoverable: false
                        borderWidthOverride: artworkImage.status === Image.Ready ? 0 : 1
                        clipCard: true
                        Image {
                            id: artworkImage
                            objectName: "hover-media-artwork"
                            anchors.fill: parent
                            // Keep a loaded cover across hovers. A new track while
                            // collapsed drops the old image and defers the next read.
                            readonly property url cover: mediaArtwork.visible ? MediaService.artwork : ""
                            readonly property bool requested: root.artworkActive
                            onCoverChanged: source = requested ? cover : ""
                            onRequestedChanged: if (requested) source = cover
                            Component.onCompleted: if (requested) source = cover
                            cache: false
                            sourceSize.width: 96
                            sourceSize.height: 96
                            asynchronous: true
                            fillMode: Image.PreserveAspectCrop
                            visible: status === Image.Ready
                        }
                        Text {
                            anchors.centerIn: parent
                            visible: artworkImage.status !== Image.Ready
                            text: Icons.disc
                            color: Theme.surfaceVariantText
                            font.family: Icons.family
                            font.pixelSize: Math.round(Theme.iconSmall
                                * Config.island.hoverIconScale)
                        }
                    }
                }
                ColumnLayout {
                    id: mediaText
                    Layout.fillWidth: true
                    spacing: 0
                    Text {
                        Layout.fillWidth: true
                        text: MediaService.title
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Math.round(Theme.textSmall
                            * Config.island.hoverTextScale)
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        text: MediaService.playing ? MediaService.artist
                            : (MediaService.paused ? "Paused · " : "Stopped · ")
                                + MediaService.artist
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.soft
                        font.pixelSize: Math.round(Theme.textCaption
                            * Config.island.hoverTextScale)
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }

    Component {
        id: audioComponent
        CompactStatus {
            textScale: Config.island.hoverTextScale
            iconScale: Config.island.hoverIconScale
            icon: AudioService.muted || !AudioService.available ? Icons.volumeMute
                : AudioService.volumePercent < 50 ? Icons.volumeLow : Icons.volume
            showValue: false
            accent: AudioService.muted ? Theme.warning
                : Theme.surfaceText
        }
    }
    Component {
        id: networkComponent
        CompactStatus {
            textScale: Config.island.hoverTextScale
            iconScale: Config.island.hoverIconScale
            icon: NetworkService.icon
            showValue: false
            accent: NetworkService.connected ? Theme.surfaceText : Theme.warning
        }
    }
    Component {
        id: bluetoothComponent
        CompactStatus {
            textScale: Config.island.hoverTextScale
            iconScale: Config.island.hoverIconScale
            icon: BluetoothService.icon
            value: ""
            showValue: false
            accent: BluetoothService.connected ? (Theme.dark ? "#8ecaff" : "#165c95")
                : Qt.alpha(Theme.surfaceVariantText, 0.7)
        }
    }
    Component {
        id: keepAwakeComponent
        CompactStatus {
            textScale: Config.island.hoverTextScale
            iconScale: Config.island.hoverIconScale
            icon: Icons.coffee
            value: ""
            showValue: false
            accent: Theme.honey
        }
    }
    Component {
        id: batteryComponent
        CompactStatus {
            textScale: Config.island.hoverTextScale
            iconScale: Config.island.hoverIconScale
            icon: BatteryService.icon
            value: BatteryService.percentageInt + "%"
            accent: BatteryService.levelColor
            valueColor: BatteryService.levelColor
        }
    }
}
