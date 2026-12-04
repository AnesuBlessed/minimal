import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

Item {
    id: root
    required property string itemId
    property bool powerHovered: false
    signal powerRequested()
    signal captureRequested()
    implicitWidth: contentLoader.item?.implicitWidth ?? 0
    implicitHeight: contentLoader.item?.implicitHeight ?? 0

    Loader {
        id: contentLoader
        anchors.centerIn: parent
        sourceComponent: root.itemId === "Weather" ? weatherComponent
            : root.itemId === "Clock" ? clockComponent
            : root.itemId === "PowerProfile" ? powerComponent : null
    }

    Component {
        id: weatherComponent
        Item {
            // Collapse to zero width when inactive so the resting row stays
            // centered even while the slot exists.
            property bool active: Config.weather.enabled && WeatherService.available
            visible: active
            implicitWidth: active ? Math.max(Math.round(14 * Config.island.restIconScale), weatherIcon.implicitWidth) : 0
            implicitHeight: active ? Math.max(20, weatherIcon.implicitHeight) : 0
            Text {
                id: weatherIcon
                anchors.centerIn: parent
                text: WeatherService.icon
                color: Theme.tertiary
                font.family: Config.appearance.monoFontFamily
                font.pixelSize: Math.round(12 * Config.island.restIconScale)
            }
        }
    }


    Component {
        id: clockComponent
        Text {
            text: ShellState.time
            color: Theme.surfaceText
            font.family: Config.appearance.monoFontFamily
            font.pixelSize: Math.round(11 * Config.island.restTextScale)
            font.weight: Font.Bold
        }
    }

    Component {
        id: powerComponent
        Item {
            implicitWidth: Math.max(18, powerIcon.implicitWidth, recordingIndicator.dotSize)
            implicitHeight: Math.max(20, powerIcon.implicitHeight, recordingIndicator.dotSize)
            Text {
                id: powerIcon
                visible: !CaptureService.recording
                anchors.centerIn: parent
                text: PowerProfileService.icon
                color: PowerProfileService.profileName === "Performance" ? Theme.warning
                    : PowerProfileService.profileName === "Power saver" ? Theme.success
                    : Theme.surfaceVariantText
                font.family: Config.appearance.monoFontFamily
                font.pixelSize: Math.round(11 * Config.island.restIconScale)
            }
            RecordingDot {
                id: recordingIndicator
                anchors.centerIn: parent
                visible: CaptureService.recording
                active: visible
                dotSize: Math.round(8 * Config.island.restIconScale)
            }
            HoverHandler { onHoveredChanged: root.powerHovered = hovered }
            TapHandler {
                onTapped: CaptureService.recording
                    ? root.captureRequested() : root.powerRequested()
            }
        }
    }
}
