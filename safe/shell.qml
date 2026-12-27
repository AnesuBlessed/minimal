import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.UPower
import Quickshell.Wayland

// Safe mode: the small shell scripts/shell-run.sh starts when the real one
// stopped three times within two minutes. It deliberately imports nothing
// from the rest of Minimal (no core/, services/ or panels/), so whatever
// broke the real shell cannot break this one too.
//
// One pill where the Island sits: workspaces, clock, battery and a "Safe
// mode" chip. Clicking it opens a card that says what happened and offers:
//   Try again          quit; shell-run.sh starts the real shell again
//   Undo last update   back to the version before the last minimal-update
//                      (scripts/rollback.sh shell), then try again
//   Save report        minimal-doctor; the card shows where the report is
//   Log out, Restart, Shut down
// The colours follow the wallpaper palette when it can be read.
ShellRoot {
    id: root

    readonly property string minimalRoot: Quickshell.env("MINIMAL_SAFE_ROOT")
        || Quickshell.shellDir.replace(/\/safe\/?$/, "")
    readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME")
        || Quickshell.env("HOME") + "/.local/state") + "/minimal"
    // Why safe mode started, one line from shell-run.sh.
    readonly property string reason: Quickshell.env("MINIMAL_SAFE_REASON")
        || "The shell stopped several times in a row."
    property bool expanded: false
    property string status: ""
    property bool rollbackAvailable: false
    property string rollbackLabel: ""

    // --- Palette ------------------------------------------------------------
    property var paletteData: ({})
    readonly property bool lightMode: paletteData.mode === "light"
    readonly property var colors: paletteData[lightMode ? "light" : "dark"] || {}
    readonly property color surface: colors.surfaceContainer || (lightMode ? "#f0ecf4" : "#202027")
    readonly property color surfaceHigh: colors.surfaceContainerHigh || (lightMode ? "#eae6ee" : "#2a2931")
    readonly property color text: colors.onSurface || (lightMode ? "#1c1b20" : "#e6e1e9")
    readonly property color mutedText: colors.onSurfaceVariant || (lightMode ? "#49464f" : "#c9c5cf")
    readonly property color accent: colors.primary || (lightMode ? "#5d5791" : "#c7c3ff")
    readonly property color accentText: colors.onPrimary || (lightMode ? "#ffffff" : "#2e2866")
    readonly property color warning: colors.warning || (lightMode ? "#805600" : "#f4c46b")
    readonly property color hairline: Qt.alpha(colors.outlineVariant || (lightMode ? "#cbc6d0" : "#48464f"), 0.6)

    FileView {
        path: root.stateDir + "/palette.json"
        printErrors: false // No palette on a fresh or failed installation.
        preload: true
        onLoaded: {
            try {
                root.paletteData = JSON.parse(text())
            } catch (error) {
                root.paletteData = ({})
            }
        }
    }

    // Safe mode has its own QML root. Relative URLs cannot climb out of it.
    readonly property string fontDir: "file://" + minimalRoot.split("/").map(encodeURIComponent).join("/")
        + "/assets/fonts/display/"
    FontLoader { id: soft; source: root.fontDir + "Jost-Regular.ttf" }
    FontLoader { id: softMedium; source: root.fontDir + "Jost-Medium.ttf" }
    readonly property string fontSoft: soft.status === FontLoader.Ready ? soft.font.family : "Jost"
    readonly property string fontMedium: softMedium.status === FontLoader.Ready ? softMedium.font.family : fontSoft

    // --- Clock and battery ----------------------------------------------------
    property date now: new Date()
    function refreshClock(): void {
        now = new Date()
        // The pill shows only HH:mm. Wake just after the next minute
        // boundary instead of polling once a second while safe mode is up.
        clockTimer.interval = Math.max(1000, 60050 - (now.getTime() % 60000))
        clockTimer.restart()
    }
    Timer {
        id: clockTimer
        interval: 1000
        running: true
        repeat: false
        onTriggered: root.refreshClock()
    }
    Component.onCompleted: refreshClock()
    readonly property var battery: UPower.displayDevice
    readonly property bool hasBattery: battery !== null && battery !== undefined
        && battery.isLaptopBattery === true
    readonly property int batteryPercent: hasBattery ? Math.round((battery.percentage || 0) * 100) : 0

    // --- Actions ----------------------------------------------------------------
    Process {
        id: rollbackCheck
        running: true
        command: ["bash", root.minimalRoot + "/scripts/rollback.sh", "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim()
                root.rollbackAvailable = line.indexOf("AVAILABLE ") === 0
                root.rollbackLabel = root.rollbackAvailable ? line.slice(10) : ""
            }
        }
    }
    Process {
        id: rollback
        command: ["bash", root.minimalRoot + "/scripts/rollback.sh", "shell"]
        stdout: StdioCollector { id: rollbackOutput }
        onExited: code => {
            if (code === 0)
                Qt.quit()
            else
                root.status = "Could not undo the update: " + (rollbackOutput.text.trim() || "see minimal-doctor")
        }
    }
    Process {
        id: doctor
        command: ["bash", root.minimalRoot + "/scripts/doctor.sh"]
        stdout: StdioCollector { id: doctorOutput }
        onExited: code => {
            const first = doctorOutput.text.split("\n")[0]
            root.status = code === 0 && first ? first : "The report could not be written."
        }
    }
    function session(action: string): void {
        Quickshell.execDetached(["bash", root.minimalRoot + "/scripts/sessionctl.sh", action])
    }

    // --- The pill and its card ------------------------------------------------
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: window
            required property var modelData
            screen: modelData
            anchors.top: true
            margins.top: 8
            exclusiveZone: 0
            color: "transparent"
            implicitWidth: Math.max(pill.width, root.expanded ? card.width : 0)
            implicitHeight: pill.height + (root.expanded ? card.height + 10 : 0)
            WlrLayershell.namespace: "minimal:safe"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: root.expanded ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

            Rectangle {
                id: pill
                anchors.horizontalCenter: parent.horizontalCenter
                width: pillRow.implicitWidth + 28
                height: 36
                radius: height / 2
                color: root.surface
                border.width: 1
                border.color: root.hairline

                Row {
                    id: pillRow
                    anchors.centerIn: parent
                    spacing: 14

                    // Workspaces on this monitor: the focused one is wider.
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5
                        Repeater {
                            model: (Hyprland.workspaces ? Hyprland.workspaces.values : [])
                                .filter(w => w.id > 0 && (!w.monitor || !window.modelData
                                    || w.monitor.name === window.modelData.name))
                                .sort((a, b) => a.id - b.id)
                            Rectangle {
                                required property var modelData
                                readonly property bool current: Hyprland.focusedWorkspace
                                    && Hyprland.focusedWorkspace.id === modelData.id
                                anchors.verticalCenter: parent.verticalCenter
                                width: current ? 16 : 6
                                height: 6
                                radius: 3
                                color: current ? root.accent : Qt.alpha(root.text, 0.35)
                            }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Qt.formatTime(root.now, "HH:mm")
                        color: root.text
                        font.family: root.fontMedium
                        font.pixelSize: 15
                    }

                    Text {
                        visible: root.hasBattery
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.batteryPercent + "%"
                        color: root.batteryPercent <= 15 ? root.warning : root.mutedText
                        font.family: root.fontSoft
                        font.pixelSize: 13
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: chipText.implicitWidth + 18
                        height: 22
                        radius: height / 2
                        color: Qt.alpha(root.warning, 0.16)
                        Text {
                            id: chipText
                            anchors.centerIn: parent
                            text: "Safe mode"
                            color: root.warning
                            font.family: root.fontMedium
                            font.pixelSize: 12
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.expanded = !root.expanded
                }
            }

            Rectangle {
                id: card
                visible: root.expanded
                anchors.top: pill.bottom
                anchors.topMargin: 10
                anchors.horizontalCenter: parent.horizontalCenter
                width: 380
                height: cardColumn.implicitHeight + 44
                radius: 22
                color: root.surface
                border.width: 1
                border.color: root.hairline
                focus: root.expanded
                Keys.onEscapePressed: root.expanded = false

                Column {
                    id: cardColumn
                    x: 22
                    y: 22
                    width: parent.width - 44
                    spacing: 14

                    Text {
                        text: "SAFE MODE"
                        color: root.warning
                        font.family: root.fontMedium
                        font.pixelSize: 11
                        font.letterSpacing: 1.4
                    }
                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: "Minimal's shell would not start, so this simple one is running. Your apps and files are fine."
                        color: root.text
                        font.family: root.fontMedium
                        font.pixelSize: 16
                        lineHeight: 1.1
                    }
                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: root.reason
                        color: root.mutedText
                        font.family: root.fontSoft
                        font.pixelSize: 13
                    }

                    SafeButton {
                        width: parent.width
                        primary: true
                        label: "Try again"
                        onClicked: Qt.quit()
                    }
                    SafeButton {
                        visible: root.rollbackAvailable
                        width: parent.width
                        label: rollback.running ? "Undoing…" : "Undo last update"
                        detail: root.rollbackLabel
                        onClicked: if (!rollback.running) rollback.running = true
                    }
                    SafeButton {
                        width: parent.width
                        label: doctor.running ? "Writing report…" : "Save a report"
                        detail: "For sharing: what failed and why"
                        onClicked: if (!doctor.running) doctor.running = true
                    }
                    Text {
                        visible: root.status !== ""
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: root.status
                        color: root.mutedText
                        font.family: root.fontSoft
                        font.pixelSize: 12
                    }

                    Rectangle { width: parent.width; height: 1; color: root.hairline }

                    Row {
                        width: parent.width
                        spacing: 8
                        SafeButton {
                            width: (parent.width - 16) / 3
                            label: "Log out"
                            onClicked: root.session("logout")
                        }
                        SafeButton {
                            width: (parent.width - 16) / 3
                            label: "Restart"
                            onClicked: root.session("reboot")
                        }
                        SafeButton {
                            width: (parent.width - 16) / 3
                            label: "Shut down"
                            onClicked: root.session("shutdown")
                        }
                    }
                }
            }
        }
    }

    component SafeButton: Rectangle {
        id: button
        property string label: ""
        property string detail: ""
        property bool primary: false
        signal clicked()
        height: detail !== "" ? 50 : 40
        radius: 14
        color: primary ? root.accent
            : buttonArea.containsMouse ? Qt.alpha(root.text, 0.10) : root.surfaceHigh
        activeFocusOnTab: true
        border.width: activeFocus ? 1 : 0
        border.color: root.accent
        Keys.onReturnPressed: clicked()
        Keys.onSpacePressed: clicked()

        Column {
            anchors.centerIn: parent
            width: parent.width - 24
            spacing: 2
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: button.label
                color: button.primary ? root.accentText : root.text
                font.family: root.fontMedium
                font.pixelSize: 13
            }
            Text {
                visible: button.detail !== ""
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: button.detail
                color: root.mutedText
                font.family: root.fontSoft
                font.pixelSize: 11
            }
        }
        MouseArea {
            id: buttonArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }
}
