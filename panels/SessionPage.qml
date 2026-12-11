import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"
import "../services/Greetings.js" as Greetings

// The power menu's content: a greeting with the uptime and battery, then
// one row of glass keys over the wallpaper (panels/PowerOverlay.qml).
//
//        ┌────┐   ┌────┐   ┌────┐   ┌────┐   ┌────┐
//        │lock│   │moon│   │exit│   │ ↻  │   │ ⏻  │
//        └────┘   └────┘   └────┘   └────┘   └────┘
//         Lock    Suspend  Log out  Restart  Shut down
//
//                 ← → choose · Enter · Esc closes
//
// Lock and Suspend run at once. The others arm first: the key lifts, the
// caption asks "Restart now?", and a second click (or Enter) confirms while
// Esc, or any other key, steps back. Letters work as shortcuts too:
// L lock, S suspend, E log out, R restart, P shut down, and H hibernate,
// which has no key of its own. Actions this machine cannot perform are left
// out rather than greyed.
FocusScope {
    id: root

    // No action is armed when the page opens. This prevents the key release
    // that invoked the surface from activating Lock or Suspend immediately.
    property int currentIndex: -1
    property bool confirmationVisible: false
    property string confirmationAction: ""
    // 1 = confirm: a second Enter or click on the armed key goes ahead.
    property int confirmationChoice: 1
    // 0..1, driven by the overlay so the keys can rise in one after another.
    property real reveal: 1

    readonly property var actions: [
        { action: "lock", title: "Lock", key: "L", icon: Icons.lock,
            confirmation: false, destructive: false },
        { action: "suspend", title: "Suspend", key: "S", icon: Icons.moon,
            confirmation: false, destructive: false },
        // Hibernate keeps no key of its own (the row stays at the five the
        // menu is about); H still reaches it where the system supports it.
        { action: "hibernate", title: "Hibernate", key: "H", icon: Icons.snowflake,
            confirmation: true, destructive: false, hidden: true },
        { action: "logout", title: "Log out", key: "E", icon: Icons.logOut,
            confirmation: true, destructive: false },
        { action: "reboot", title: "Restart", key: "R", icon: Icons.rotateCcw,
            confirmation: true, destructive: false },
        { action: "shutdown", title: "Shut down", key: "P", icon: Icons.power,
            confirmation: true, destructive: true }
    ]

    readonly property var pendingDetails: {
        for (const entry of actions) {
            if (entry.action === confirmationAction)
                return entry
        }
        return ({ title: "", action: "", icon: "", destructive: false })
    }

    readonly property string caption: {
        if (SessionService.actionError.length > 0)
            return SessionService.actionError
        if (confirmationVisible)
            return pendingDetails.title + " now?"
        return ""
    }

    signal dismissRequested()

    // "Golden hour, Anesu": a line for this part of the day, the same one
    // the lock screen shows (services/Greetings.js), with $USER.
    readonly property string greeting: {
        const user = SystemService.userName
        return Greetings.greet(ShellState.now,
            user.length > 0 ? user.charAt(0).toUpperCase() + user.slice(1) : "")
    }
    readonly property string sessionDetails: {
        const parts = []
        if (SystemService.uptimeLabel.length > 0)
            parts.push("Up " + SystemService.uptimeLabel)
        if (BatteryService.available)
            parts.push(BatteryService.percentageInt + "% battery"
                + (BatteryService.charging ? ", charging" : ""))
        return parts.join("  ·  ")
    }

    function available(index: int): bool {
        const entry = actions[index]
        return !!entry && !entry.hidden && SessionService.isAvailable(entry.action)
    }

    function cancelConfirmation(): bool {
        if (!confirmationVisible)
            return false
        confirmationVisible = false
        confirmationAction = ""
        confirmationChoice = 1
        return true
    }

    function requestAction(index: int): void {
        const entry = actions[index]
        if (!entry || !SessionService.isAvailable(entry.action) || SessionService.executing)
            return
        currentIndex = index
        if (entry.confirmation) {
            // A second press on the armed key is the confirmation.
            if (confirmationVisible && confirmationAction === entry.action) {
                chooseConfirmation(true)
                return
            }
            confirmationAction = entry.action
            confirmationChoice = 1
            confirmationVisible = true
            return
        }
        cancelConfirmation()
        if (SessionService.schedule(entry.action))
            dismissRequested()
    }

    function finishConfirmation(): void {
        if (confirmationChoice === 0) {
            cancelConfirmation()
            return
        }
        const action = confirmationAction
        if (SessionService.schedule(action)) {
            confirmationVisible = false
            dismissRequested()
        }
    }

    function chooseConfirmation(confirm: bool): void {
        if (confirm) {
            confirmationChoice = 1
            finishConfirmation()
        } else {
            cancelConfirmation()
        }
    }

    // Left/right step over the keys that are actually shown.
    function moveSelection(step: int): void {
        cancelConfirmation()
        if (currentIndex < 0) {
            currentIndex = step < 0 ? lastAvailable() : firstAvailable()
            return
        }
        let next = currentIndex
        for (let i = 0; i < actions.length; ++i) {
            next = (next + step + actions.length) % actions.length
            if (available(next)) {
                currentIndex = next
                return
            }
        }
    }

    function firstAvailable(): int {
        for (let i = 0; i < actions.length; ++i)
            if (available(i)) return i
        return -1
    }

    function lastAvailable(): int {
        for (let i = actions.length - 1; i >= 0; --i)
            if (available(i)) return i
        return -1
    }

    function reset(): void {
        currentIndex = -1
        confirmationVisible = false
        confirmationAction = ""
        confirmationChoice = 1
        SessionService.refresh()
        Qt.callLater(() => root.forceActiveFocus())
    }

    onVisibleChanged: if (visible) reset()

    Keys.onPressed: event => {
        // A held key never counts as a second press: auto-repeat must not
        // confirm Restart or Shut down. Arrows may repeat to move.
        const arrow = event.key === Qt.Key_Left || event.key === Qt.Key_Right
            || event.key === Qt.Key_Up || event.key === Qt.Key_Down
        if (event.isAutoRepeat && !arrow) {
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Up
                || event.key === Qt.Key_Backtab) {
            moveSelection(-1)
            event.accepted = true
        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down
                || event.key === Qt.Key_Tab) {
            moveSelection(1)
            event.accepted = true
        } else if (event.key === Qt.Key_Home) {
            cancelConfirmation()
            currentIndex = firstAvailable()
            event.accepted = true
        } else if (event.key === Qt.Key_End) {
            cancelConfirmation()
            currentIndex = lastAvailable()
            event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Space) {
            if (confirmationVisible)
                finishConfirmation()
            else
                requestAction(currentIndex)
            event.accepted = true
        } else if (event.text.length === 1) {
            const letter = event.text.toUpperCase()
            const index = actions.findIndex(entry => entry.key === letter)
            if (index >= 0) {
                // While something is armed, another letter only steps back.
                if (confirmationVisible && actions[index].action !== confirmationAction)
                    cancelConfirmation()
                else
                    requestAction(index)
                event.accepted = true
            } else if (cancelConfirmation()) {
                event.accepted = true
            }
        }
    }

    ColumnLayout {
        anchors.centerIn: parent
        spacing: Theme.space5

        ColumnLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: 4
            opacity: root.reveal
            transform: Translate { y: (1 - root.reveal) * 10 }

            Text {
                objectName: "session-greeting"
                Layout.alignment: Qt.AlignHCenter
                text: root.greeting
                color: Qt.alpha("#ffffff", 0.96)
                font.family: Typefaces.softMedium
                font.weight: Font.Medium
                font.pixelSize: Theme.textBody + 8
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                visible: text.length > 0
                text: root.sessionDetails
                color: Qt.alpha("#ffffff", 0.55)
                font.family: Config.appearance.fontFamily
                font.pixelSize: Theme.textCaption + 1
                font.features: { "tnum": 1 }
            }
        }

        Row {
            id: keys
            Layout.alignment: Qt.AlignHCenter
            // No gaps: each cell is its key's whole click target, so only
            // clicks clear of the row reach the backdrop and close the menu.
            spacing: 0

            Repeater {
                model: root.actions

                Item {
                    id: cell
                    required property var modelData
                    required property int index
                    readonly property bool shown: !modelData.hidden
                        && SessionService.isAvailable(modelData.action)
                    readonly property bool selected: index === root.currentIndex
                    readonly property bool armed: root.confirmationVisible
                        && root.confirmationAction === modelData.action
                    readonly property bool lit: selected || armed || keyHover.hovered
                    readonly property color tone: armed && modelData.destructive
                        ? Theme.error : armed ? Theme.warning : "#ffffff"
                    // Stagger: each key rises a beat after the one before.
                    readonly property real rise: Math.max(0, Math.min(1,
                        root.reveal * 1.6 - index * 0.12))

                    visible: shown
                    width: 106
                    height: keyFace.height + Theme.space3 + label.height
                    opacity: rise * (root.confirmationVisible && !armed ? 0.38 : 1)
                    transform: Translate { y: (1 - cell.rise) * 18 }

                    Behavior on opacity {
                        NumberAnimation { duration: Animations.fast }
                    }

                    Rectangle {
                        id: keyFace
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 76
                        height: 76
                        radius: 22
                        scale: cell.lit ? 1.05 : 1
                        // Glass key: a faint fill, a hairline rim that brightens
                        // when lit, and a soft sheen across the top half.
                        color: Qt.alpha(cell.armed ? cell.tone : "#ffffff",
                            cell.armed ? 0.16 : cell.lit ? 0.18 : 0.06)
                        border.width: cell.lit ? 1.5 : 1
                        border.color: Qt.alpha(cell.armed ? cell.tone : "#ffffff",
                            cell.lit ? 0.6 : 0.14)

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 1
                            height: parent.height * 0.5
                            radius: parent.radius - 1
                            gradient: Gradient {
                                GradientStop { position: 0; color: Qt.alpha("#ffffff", cell.lit ? 0.14 : 0.07) }
                                GradientStop { position: 1; color: Qt.alpha("#ffffff", 0) }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: cell.modelData.icon
                            color: cell.armed ? cell.tone : Qt.alpha("#ffffff", cell.lit ? 1 : 0.78)
                            font.family: Icons.family
                            font.pixelSize: 26
                        }

                        Behavior on scale {
                            NumberAnimation { duration: Animations.normal; easing.type: Easing.OutBack }
                        }
                        Behavior on color {
                            ColorAnimation { duration: Animations.fast }
                        }
                        Behavior on border.color {
                            ColorAnimation { duration: Animations.fast }
                        }
                    }

                    Text {
                        id: label
                        anchors.top: keyFace.bottom
                        anchors.topMargin: Theme.space3
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: cell.modelData.title
                        color: Qt.alpha("#ffffff", cell.lit ? 0.96 : 0.62)
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Theme.textSmall
                        font.weight: cell.lit ? Font.DemiBold : Font.Medium
                        Behavior on color {
                            ColorAnimation { duration: Animations.fast }
                        }
                    }

                    HoverHandler {
                        id: keyHover
                        enabled: cell.shown
                        cursorShape: Qt.PointingHandCursor
                        onHoveredChanged: {
                            if (hovered && !root.confirmationVisible)
                                root.currentIndex = cell.index
                        }
                    }
                    TapHandler {
                        enabled: cell.shown
                        // Exclusive on press, so the backdrop never sees it.
                        gesturePolicy: TapHandler.ReleaseWithinBounds
                        onTapped: root.requestAction(cell.index)
                    }
                }
            }
        }

        // The caption names the key in focus, asks for confirmation, or
        // reports a failed action. Below it, the keyboard hint.
        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredHeight: Theme.textBody * 1.6
            text: root.caption
            opacity: root.reveal
            color: SessionService.actionError.length > 0 ? Theme.error
                : root.confirmationVisible
                    ? (root.pendingDetails.destructive ? Theme.error : Theme.warning)
                    : Qt.alpha("#ffffff", 0.9)
            font.family: Config.appearance.fontFamily
            font.pixelSize: Theme.textBody
            font.weight: Font.DemiBold
            font.letterSpacing: 0.4
        }

        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: -Theme.space4
            opacity: root.reveal * 0.9
            text: root.confirmationVisible
                ? "Enter or click again to confirm · Esc to go back"
                : "← → to choose · Enter · Esc to close"
            color: Qt.alpha("#ffffff", 0.42)
            font.family: Config.appearance.fontFamily
            font.pixelSize: Theme.textCaption
        }
    }
}
