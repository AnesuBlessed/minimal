import QtQuick
import QtQuick.Window
import QtQuick.Controls
import SddmComponents

// Minimal's login screen. It mirrors the lock screen (hypr/hyprlock.conf) so
// logging in and unlocking feel like the same place:
//
//      Good evening
//    █S██ ███
//    █A █ █   DECEMBER
//    █T █ ███ 20:41                 ( avatar )
//    █U █   █ ────                    ANESU
//    █R██ ███ ☁ 24°          ┌──────────────────────┐
//     D       Partly cloudy  │ lock   Password  [↵] │
//     A                      └──────────────────────┘
//     Y                        PRESS ENTER TO LOG IN
//
//   session · layout · keyboard              sleep  restart  shut down
//
// The SilentSDDM engine still provides the session, keyboard layout and
// on-screen keyboard menus (MenuArea, CVKeyboard) and the background video;
// this file keeps the properties and functions they and Main.qml rely on.
Item {
    id: loginScreen
    signal close
    signal toggleLayoutPopup

    state: "normal"
    property bool stateChanging: false
    function safeStateChange(newState) {
        if (!stateChanging) {
            stateChanging = true
            state = newState
            stateChanging = false
        }
    }
    onStateChanged: {
        if (state === "normal")
            resetFocus()
    }

    readonly property alias password: passwordField
    readonly property alias loginButton: passwordlessButton
    readonly property alias loginContainer: loginContainer

    readonly property real u: Minimal.unit(height > 0 ? height : 1080)
    property date now: new Date()

    property bool showKeyboard: !Config.virtualKeyboardStartHidden
    // The engine's MenuArea still reads and clears this; Minimal has no
    // separate user-picker mode (users switch with the arrows by the name).
    property bool isSelectingUser: false
    property bool foundUsers: userModel.count > 0

    property int computedInputMethodHintsOnly: Config.virtualKeyboardRestrictInput === "digits"
        ? Qt.ImhDigitsOnly : Qt.ImhNone

    // Login info
    property int sessionIndex: 0
    property int userIndex: -1
    property string userName: ""
    property string userRealName: ""
    property string userIcon: ""
    property bool userNeedsPassword: true

    // What the caption under the field says, and in which colour.
    property string message: ""
    property string messageKind: "" // "", "warning" or "error"
    readonly property string caption: state === "authenticating" ? "Logging in"
        : message.length > 0 ? message
        : root.capsLockOn && userNeedsPassword ? (textConstants.capslockWarning || "Caps Lock is on")
        : "Press Enter to log in"
    readonly property color captionColor: state === "authenticating" ? Minimal.accent
        : message.length > 0 ? (messageKind === "error" ? Minimal.critical : Minimal.accent)
        : root.capsLockOn && userNeedsPassword ? Minimal.accent
        : Minimal.muted

    function login() {
        // One request at a time: repeated Return presses while SDDM is
        // still checking must not queue more logins.
        if (state === "authenticating")
            return
        const user = foundUsers ? userName : userField.text
        if (user && user !== "") {
            message = ""
            passwordField.failed = false
            safeStateChange("authenticating")
            sddm.login(user, passwordField.text, sessionIndex)
        } else {
            warn(textConstants.promptUser || "Enter your user name", "error")
        }
    }

    function warn(text: string, kind: string): void {
        message = text
        messageKind = kind
    }

    Connections {
        target: sddm
        function onLoginSucceeded() {
            loginContainer.opacity = 0
            poster.opacity = 0
        }
        function onLoginFailed() {
            loginScreen.safeStateChange("normal")
            passwordField.text = ""
            passwordField.failed = true
            passwordField.shake()
            loginScreen.warn(textConstants.loginFailed || "Wrong password, try again", "error")
        }
        function onInformationMessage(text) {
            loginScreen.warn(text, "error")
        }
    }

    function updateCapsLock() {
        // The caption reads root.capsLockOn directly; a stale message about
        // Caps Lock should not linger once it changes.
        if (messageKind === "warning")
            message = ""
    }

    function resetFocus() {
        if (!loginScreen.enabled)
            return
        if (!foundUsers)
            userField.input.forceActiveFocus()
        else if (userNeedsPassword)
            passwordField.input.forceActiveFocus()
        else
            passwordlessButton.forceActiveFocus()
    }

    function selectUser(index: int): void {
        // Never switch while a login is pending: the answer belongs to the
        // account that asked.
        if (!foundUsers || state === "authenticating")
            return
        const count = userModel.rowCount()
        userIndex = ((index % count) + count) % count
        const modelIndex = userModel.index(userIndex, 0)
        userName = userModel.data(modelIndex, 257) || ""
        userRealName = userModel.data(modelIndex, 258) || ""
        userIcon = userModel.data(modelIndex, 260) || ""
        userNeedsPassword = userModel.data(modelIndex, 261) !== false
        passwordField.text = ""
        passwordField.failed = false
        message = ""

        // Each account starts from its own preference (or the last session),
        // never the previous account's.
        menuArea.customSessionIndex = -1
        const preferred = Config.getUserOption(userName, "preferred-session")
        if (preferred) {
            for (let i = 0; i < sessionModel.count; ++i) {
                const sessionName = String(sessionModel.data(sessionModel.index(i, 0), 260)).toLowerCase()
                if (sessionName === preferred)
                    menuArea.customSessionIndex = i
            }
        }
        Qt.callLater(resetFocus)
    }

    Component.onCompleted: {
        if (foundUsers) {
            const last = userModel.lastIndex
            selectUser(last >= 0 && last < userModel.rowCount() ? last : 0)
        }
        if (clockTimer.running)
            refreshClock()
    }

    // The poster shows days, a greeting and HH:mm, so refresh just after each
    // minute boundary and only while the login screen is the visible state.
    function refreshClock(): void {
        loginScreen.now = new Date()
        clockTimer.interval = Math.max(1000, 60050 - (Date.now() % 60000))
        clockTimer.restart()
    }
    Timer {
        id: clockTimer
        interval: 1000
        repeat: false
        running: loginScreen.enabled
        onRunningChanged: if (running) refreshClock()
        onTriggered: refreshClock()
    }

    // Scrims: a soft shade behind the poster and along the bottom edge, so
    // light wallpapers and videos keep the type readable.
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0.42) }
            GradientStop { position: 0.38; color: Qt.rgba(0, 0, 0, 0.16) }
            GradientStop { position: 0.7; color: Qt.rgba(0, 0, 0, 0) }
        }
    }
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: parent.height * 0.4
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0) }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.38) }
        }
    }

    MinimalPoster {
        id: poster
        // Match lock-layout.sh's 800 x 650 reference bounds.
        u: Math.min(1, loginScreen.width / 800, loginScreen.height / 650)
        now: loginScreen.now
        anchors.left: parent.left
        anchors.leftMargin: 64 * u
        anchors.verticalCenter: parent.verticalCenter
        Behavior on opacity {
            enabled: Config.enableAnimations
            NumberAnimation { duration: 260 }
        }
    }

    Column {
        id: loginContainer
        anchors.horizontalCenter: parent.horizontalCenter
        // Lower centre, like hyprlock's field; higher while the on-screen
        // keyboard is open so it fits underneath.
        y: parent.height * (loginScreen.showKeyboard ? 0.24 : 0.56)
        Behavior on y {
            enabled: Config.enableAnimations
            NumberAnimation { duration: 260; easing.type: Easing.OutCubic }
        }
        spacing: 0
        scale: 0.96
        transformOrigin: Item.Top
        Behavior on scale {
            enabled: Config.enableAnimations
            NumberAnimation { duration: 420; easing.type: Easing.OutCubic }
        }
        Behavior on opacity {
            enabled: Config.enableAnimations
            NumberAnimation { duration: 260 }
        }

        // Avatar: the shared Minimal picture, a circle in a thin accent ring.
        Item {
            id: avatar
            anchors.horizontalCenter: parent.horizontalCenter
            visible: loginScreen.foundUsers
            width: 104 * loginScreen.u
            height: width
            readonly property string source: Config.avatarImage !== "" ? "file://" + Config.avatarImage
                : loginScreen.userIcon !== "" ? "file://" + loginScreen.userIcon : ""
            property string shown: ""

            Image {
                id: avatarProbe
                visible: false
                asynchronous: true
                source: avatar.source
                onStatusChanged: {
                    if (status === Image.Ready) {
                        avatar.shown = source.toString()
                        avatarCanvas.loadImage(avatar.shown)
                    } else if (status === Image.Error && loginScreen.userIcon !== ""
                            && source.toString() !== "file://" + loginScreen.userIcon) {
                        source = "file://" + loginScreen.userIcon
                    } else if (status === Image.Error) {
                        avatar.shown = ""
                        avatarCanvas.requestPaint()
                    }
                }
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: -5 * loginScreen.u
                radius: width / 2
                color: Qt.rgba(0, 0, 0, 0.18)
            }

            Canvas {
                id: avatarCanvas
                anchors.fill: parent
                antialiasing: true
                onImageLoaded: requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    ctx.clearRect(0, 0, width, height)
                    const radius = width / 2
                    ctx.save()
                    ctx.beginPath()
                    ctx.arc(radius, radius, radius, 0, Math.PI * 2)
                    ctx.closePath()
                    ctx.clip()
                    ctx.fillStyle = Minimal.glass
                    ctx.fillRect(0, 0, width, height)
                    if (avatar.shown !== "" && isImageLoaded(avatar.shown)) {
                        const iw = avatarProbe.implicitWidth
                        const ih = avatarProbe.implicitHeight
                        const side = Math.min(iw, ih)
                        ctx.drawImage(avatar.shown, (iw - side) / 2, (ih - side) / 2, side, side,
                            0, 0, width, height)
                    }
                    ctx.restore()
                }
            }

            // Initial, when there is no picture at all
            Text {
                anchors.centerIn: parent
                visible: avatar.shown === ""
                text: (loginScreen.userRealName || loginScreen.userName || "?").charAt(0).toUpperCase()
                color: Minimal.text
                font.family: Minimal.heading
                font.weight: Font.Bold
                font.pixelSize: 40 * loginScreen.u
            }

            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: "transparent"
                border.width: Math.max(1, 2 * loginScreen.u)
                border.color: Minimal.accent
            }
        }

        Item {
            width: 1
            height: 18 * loginScreen.u
            visible: loginScreen.foundUsers
        }

        // Name, with arrows to switch when the machine has several users.
        Row {
            id: nameRow
            anchors.horizontalCenter: parent.horizontalCenter
            visible: loginScreen.foundUsers
            spacing: 14 * loginScreen.u
            // Fixed height: the arrows (taller than the name) must not move
            // the field when they appear.
            height: 24 * loginScreen.u
            readonly property bool several: userModel.count > 1

            UserArrow {
                anchors.verticalCenter: parent.verticalCenter
                visible: nameRow.several
                glyph: Minimal.iconLeft
                label: "Previous user"
                onActivated: loginScreen.selectUser(loginScreen.userIndex - 1)
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: (loginScreen.userRealName || loginScreen.userName).toUpperCase()
                color: Minimal.text
                font.family: Minimal.heading
                font.weight: Font.Bold
                font.pixelSize: 17 * loginScreen.u
                font.letterSpacing: 4 * loginScreen.u
            }
            UserArrow {
                anchors.verticalCenter: parent.verticalCenter
                visible: nameRow.several
                glyph: Minimal.iconRight
                label: "Next user"
                onActivated: loginScreen.selectUser(loginScreen.userIndex + 1)
            }
        }

        Item {
            width: 1
            height: 24 * loginScreen.u
        }

        // No accounts listed by SDDM: ask for the user name first.
        MinimalField {
            id: userField
            anchors.horizontalCenter: parent.horizontalCenter
            visible: !loginScreen.foundUsers
            u: loginScreen.u
            isPassword: false
            placeholder: textConstants.userName || "User name"
            inputMethodHints: loginScreen.computedInputMethodHintsOnly
            enabled: loginScreen.state !== "authenticating"
            onAccepted: passwordField.input.forceActiveFocus()
        }
        Item {
            width: 1
            height: 12 * loginScreen.u
            visible: userField.visible
        }

        MinimalField {
            id: passwordField
            anchors.horizontalCenter: parent.horizontalCenter
            visible: loginScreen.userNeedsPassword || !loginScreen.foundUsers
            u: loginScreen.u
            placeholder: textConstants.password || "Password"
            capsLock: root.capsLockOn
            busy: loginScreen.state === "authenticating"
            inputMethodHints: loginScreen.computedInputMethodHintsOnly
            enabled: loginScreen.state === "normal" || loginScreen.state === "authenticating"
            onAccepted: loginScreen.login()
        }

        // An account without a password gets a plain button instead.
        Rectangle {
            id: passwordlessButton
            anchors.horizontalCenter: parent.horizontalCenter
            visible: loginScreen.foundUsers && !loginScreen.userNeedsPassword
            width: 220 * loginScreen.u
            height: 52 * loginScreen.u
            radius: 8 * loginScreen.u
            color: passwordlessArea.containsMouse || activeFocus ? Qt.rgba(1, 1, 1, 0.12) : Minimal.glass
            border.width: 1
            border.color: activeFocus ? Minimal.accent : Minimal.hairline
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: textConstants.login || "Log in"
            Keys.onReturnPressed: loginScreen.login()
            Keys.onEnterPressed: loginScreen.login()
            Keys.onSpacePressed: loginScreen.login()

            Text {
                anchors.centerIn: parent
                text: (textConstants.login || "Log in").toUpperCase()
                color: Minimal.text
                font.family: Minimal.headingSemiBold
                font.weight: Font.DemiBold
                font.pixelSize: 13 * loginScreen.u
                font.letterSpacing: 2.6 * loginScreen.u
            }
            MouseArea {
                id: passwordlessArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                enabled: loginScreen.state === "normal"
                onClicked: loginScreen.login()
            }
        }

        Item {
            width: 1
            height: 18 * loginScreen.u
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: loginScreen.caption.toUpperCase()
            color: loginScreen.captionColor
            font.family: Minimal.headingSemiBold
            font.weight: Font.DemiBold
            font.pixelSize: 11 * loginScreen.u
            font.letterSpacing: 2.4 * loginScreen.u
            Behavior on color {
                enabled: Config.enableAnimations
                ColorAnimation { duration: 160 }
            }
        }
    }

    MinimalPower {
        id: powerRow
        u: loginScreen.u
        enabled: loginScreen.state !== "authenticating"
        opacity: enabled ? 1 : 0.4
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 56 * loginScreen.u
        // Icons share a centre line with the engine's session/layout buttons
        // on the left, whatever the screen size.
        anchors.bottomMargin: Math.max(8, (Config.menuAreaButtonsMarginBottom + Config.menuAreaButtonsSize / 2)
            * Config.automaticScale(Screen.devicePixelRatio) - powerRow.rowHeight / 2)
    }

    MenuArea {
        id: menuArea
    }
    CVKeyboard {}

    Keys.onPressed: function (event) {
        if (event.key === Qt.Key_Escape) {
            if (loginScreen.state === "authenticating") {
                event.accepted = false
                return
            }
            if (Config.lockScreenDisplay)
                loginScreen.close()
            passwordField.text = ""
            loginScreen.message = ""
        } else if (event.key === Qt.Key_CapsLock) {
            root.capsLockOn = !root.capsLockOn
        } else if (loginScreen.foundUsers && userModel.count > 1
                && (event.modifiers & Qt.AltModifier)
                && (event.key === Qt.Key_Left || event.key === Qt.Key_Right)) {
            loginScreen.selectUser(loginScreen.userIndex + (event.key === Qt.Key_Left ? -1 : 1))
        }
        event.accepted = true
    }

    MouseArea {
        z: -1
        anchors.fill: parent
        hoverEnabled: true
        onClicked: loginScreen.resetFocus()
        onWheel: event => {
            if (loginScreen.foundUsers && userModel.count > 1)
                loginScreen.selectUser(loginScreen.userIndex + (event.angleDelta.y < 0 ? 1 : -1))
        }
    }

    component UserArrow: Item {
        id: arrow
        property string glyph: ""
        property string label: ""
        signal activated
        anchors.verticalCenter: parent.verticalCenter
        width: 26 * loginScreen.u
        height: 26 * loginScreen.u
        Accessible.role: Accessible.Button
        Accessible.name: label
        Text {
            anchors.centerIn: parent
            text: arrow.glyph
            color: arrowArea.containsMouse ? Minimal.accent : Minimal.text
            opacity: arrowArea.containsMouse ? 1 : 0.6
            font.family: Minimal.icons
            font.pixelSize: 16 * loginScreen.u
        }
        MouseArea {
            id: arrowArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: arrow.activated()
        }
    }
}
