import QtQuick

// The lock screen's power row for the greeter: thin Lucide outlines resting
// at 72% white, no card behind them. Hover lifts an icon into the wallpaper
// accent and names it in the caption above, in the poster's wide capitals.
// Restart and Shut down take two clicks: the first arms the button for three
// seconds ("CLICK AGAIN TO RESTART"), so a stray click never ends anything.
//
//                       RESTART          <- caption on hover
//              sleep    restart   shut down
Item {
    id: power

    property real u: 1
    property string hovered: ""
    property string armed: ""

    readonly property var actions: [
        { id: "sleep", label: "Sleep", icon: Minimal.iconSleep, confirm: false,
            available: typeof sddm !== "undefined" && sddm.canSuspend },
        { id: "restart", label: "Restart", icon: Minimal.iconRestart, confirm: true,
            available: typeof sddm !== "undefined" && sddm.canReboot },
        { id: "shutdown", label: "Shut down", icon: Minimal.iconPower, confirm: true,
            available: typeof sddm !== "undefined" && sddm.canPowerOff }
    ]
    readonly property string caption: armed.length > 0
        ? "Click again to " + labelFor(armed).toLowerCase()
        : hovered.length > 0 ? labelFor(hovered) : ""

    readonly property real rowHeight: row.height
    implicitWidth: row.width
    implicitHeight: captionText.height + 10 * u + row.height

    function labelFor(id: string): string {
        const action = actions.find(entry => entry.id === id)
        return action ? action.label : ""
    }

    function run(action): void {
        if (!power.enabled)
            return
        if (action.confirm && armed !== action.id) {
            armed = action.id
            disarm.restart()
            return
        }
        armed = ""
        disarm.stop()
        if (action.id === "sleep")
            sddm.suspend()
        else if (action.id === "restart")
            sddm.reboot()
        else if (action.id === "shutdown")
            sddm.powerOff()
    }

    Timer {
        id: disarm
        interval: 3000
        onTriggered: power.armed = ""
    }

    Text {
        id: captionText
        anchors.horizontalCenter: parent.horizontalCenter
        text: power.caption.toUpperCase()
        opacity: power.caption.length > 0 ? 1 : 0
        color: power.armed.length > 0 ? Minimal.accent : Minimal.text
        font.family: Minimal.headingSemiBold
        font.weight: Font.DemiBold
        font.pixelSize: 11 * power.u
        font.letterSpacing: 2.2 * power.u
        Behavior on opacity {
            enabled: Config.enableAnimations
            NumberAnimation { duration: 140 }
        }
    }

    Row {
        id: row
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        spacing: 4 * power.u

        Repeater {
            model: power.actions.filter(action => action.available)
            delegate: Item {
                id: cell
                required property var modelData
                readonly property bool lit: power.hovered === modelData.id || power.armed === modelData.id
                width: 60 * power.u
                height: 56 * power.u
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: modelData.label
                // A held key repeats; only a fresh press counts, so holding
                // Return cannot arm and confirm in one go.
                Keys.onReturnPressed: event => { if (!event.isAutoRepeat) power.run(modelData) }
                Keys.onSpacePressed: event => { if (!event.isAutoRepeat) power.run(modelData) }
                onActiveFocusChanged: power.hovered = activeFocus ? modelData.id
                    : (power.hovered === modelData.id ? "" : power.hovered)

                Rectangle {
                    anchors.centerIn: parent
                    width: 44 * power.u
                    height: 44 * power.u
                    radius: width / 2
                    color: Qt.rgba(1, 1, 1, cell.lit ? 0.08 : 0)
                    border.width: cell.activeFocus ? 1 : 0
                    border.color: Minimal.accent
                    Behavior on color {
                        enabled: Config.enableAnimations
                        ColorAnimation { duration: 140 }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    text: cell.modelData.icon
                    color: cell.lit ? Minimal.accent : Minimal.text
                    opacity: cell.lit ? 1 : 0.72
                    font.family: Minimal.icons
                    font.pixelSize: 22 * power.u
                    Behavior on color {
                        enabled: Config.enableAnimations
                        ColorAnimation { duration: 140 }
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: power.hovered = cell.modelData.id
                    onExited: if (power.hovered === cell.modelData.id) power.hovered = ""
                    onClicked: power.run(cell.modelData)
                }
            }
        }
    }
}
