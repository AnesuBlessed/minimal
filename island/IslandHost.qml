import QtQuick
import Quickshell
import Quickshell.Wayland
import "../core"

// Recreate the small layer surface when crossing the compositor blur boundary.
// Persistent services remain live; AppearanceService restores its page after
// this short compositor-boundary swap. A failed inner Loader must not leave a
// silently blank Island: show a recoverable surface and log the failure.
Scope {
    id: host
    required property var screen
    property bool surfaceLoadEnabled: true
    property bool loadFailed: false
    property bool failureNoticeSent: false

    function retrySurface(): void {
        surfaceLoadEnabled = false
        Qt.callLater(() => surfaceLoadEnabled = true)
    }

    Loader {
        id: islandLoader
        active: host.surfaceLoadEnabled
        sourceComponent: SurfaceMaterial.glass
            ? glassIsland : solidIsland
        onStatusChanged: {
            if (status === Loader.Error) {
                host.loadFailed = true
                console.warn("Minimal: the Island surface could not load; showing recovery notice")
                if (!host.failureNoticeSent) {
                    host.failureNoticeSent = true
                    Quickshell.execDetached(["notify-send", "-a", "Minimal", "-u", "critical",
                        "The Island could not load",
                        "Run minimal-doctor for details; click the on-screen notice to retry."])
                }
            } else if (status === Loader.Ready) {
                host.loadFailed = false
            }
        }
    }

    Component {
        id: solidIsland
        Island {
            screen: host.screen
            glassLayer: false
        }
    }

    Component {
        id: glassIsland
        Island {
            screen: host.screen
            glassLayer: true
        }
    }

    PanelWindow {
        screen: host.screen
        anchors.top: true
        margins.top: Theme.space3
        visible: host.loadFailed
        exclusiveZone: 0
        implicitWidth: recoveryCard.width
        implicitHeight: recoveryCard.height
        color: "transparent"
        WlrLayershell.namespace: "minimal:island:load-error"
        WlrLayershell.layer: WlrLayer.Top

        Rectangle {
            id: recoveryCard
            width: Math.min(440, recoveryText.implicitWidth + Theme.space5 * 2)
            height: recoveryText.implicitHeight + Theme.space4 * 2
            radius: height / 2
            color: Theme.surfaceContainer
            border.width: 1
            border.color: Theme.hairline
            Accessible.role: Accessible.Button
            Accessible.name: "Retry loading The Island"

            Text {
                id: recoveryText
                anchors.centerIn: parent
                width: parent.width - Theme.space5 * 2
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: "The Island could not load. Click to retry, or run minimal-doctor."
                color: Theme.surfaceText
                font.family: Typefaces.soft
                font.pixelSize: Theme.textBody
            }

            TapHandler { onTapped: host.retrySurface() }
        }
    }
}
