import "."
import QtQuick
import SddmComponents
import QtQuick.Effects
import QtMultimedia
import "components"

Item {
    id: root
    state: Config.lockScreenDisplay ? "lockState" : "loginState"

    // TODO: Add own translations: https://github.com/sddm/sddm/wiki/Localization
    TextConstants {
        id: textConstants
    }

    property bool capsLockOn: false
    Component.onCompleted: {
        if (keyboard)
            capsLockOn = keyboard.capsLock;
    }
    onCapsLockOnChanged: {
        loginScreen.updateCapsLock();
    }

    states: [
        State {
            name: "lockState"
            PropertyChanges {
                target: lockScreen
                opacity: 1.0
            }
            PropertyChanges {
                target: loginScreen
                opacity: 0.0
            }
            PropertyChanges {
                target: loginScreen.loginContainer
                scale: 0.5
            }
            PropertyChanges {
                target: backgroundEffect
                blurMax: Config.lockScreenBlur
                brightness: Config.lockScreenBrightness
                saturation: Config.lockScreenSaturation
            }
        },
        State {
            name: "loginState"
            PropertyChanges {
                target: lockScreen
                opacity: 0.0
            }
            PropertyChanges {
                target: loginScreen
                opacity: 1.0
            }
            PropertyChanges {
                target: loginScreen.loginContainer
                scale: 1.0
            }
            PropertyChanges {
                target: backgroundEffect
                blurMax: Config.loginScreenBlur
                brightness: Config.loginScreenBrightness
                saturation: Config.loginScreenSaturation
            }
        }
    ]
    transitions: Transition {
        enabled: Config.enableAnimations
        PropertyAnimation {
            duration: 150
            properties: "opacity"
        }
        PropertyAnimation {
            duration: 400
            properties: "blurMax"
        }
        PropertyAnimation {
            duration: 400
            properties: "brightness"
        }
        PropertyAnimation {
            duration: 400
            properties: "saturation"
        }
    }

    Item {
        id: mainFrame

        property variant geometry: screenModel.geometry(screenModel.primary)
        // x: geometry.x
        // y: geometry.y
        // width: geometry.width
        // height: geometry.height
		anchors.fill: parent

        // AnimatedImage { // `.gif`s are seg faulting with multi monitors... QT/SDDM issue?
        Image {
            // Background
            id: backgroundImage
            property string tsource: root.state === "lockState" ? Config.lockScreenBackground : Config.loginScreenBackground

            property bool isVideo: {
                if (!tsource || tsource.toString().length === 0)
                    return false;
                var parts = tsource.toString().split(".");
                if (parts.length === 0)
                    return false;
                var ext = parts[parts.length - 1].toLowerCase();
                return ["avi", "mp4", "mov", "mkv", "m4v", "webm"].indexOf(ext) !== -1;
            }
            property bool displayColor: root.state === "lockState" && Config.lockScreenUseBackgroundColor || root.state === "loginState" && Config.loginScreenUseBackgroundColor
            property string placeholder: Config.animatedBackgroundPlaceholder // Idea stolen from astronaut-theme. Not a fan of it, but works...
            // The placeholder is only needed until the video draws its first
            // frames; afterwards it would be a second full-screen texture
            // under every video frame.
            property bool videoShowing: false

            anchors.fill: parent
            source: !isVideo ? "backgrounds/" + tsource
                : (videoShowing || placeholder.length === 0 ? "" : "backgrounds/" + placeholder)
            cache: true
            mipmap: true
            fillMode: {
                if (Config.backgroundFillMode === "stretch") {
                    return Image.Stretch;
                } else if (Config.backgroundFillMode === "fit") {
                    return Image.PreserveAspectFit;
                } else {
                    return Image.PreserveAspectCrop;
                }
            }

            function updateVideo() {
                if (isVideo && tsource.toString().length > 0) {
                    // Minimal's selected video is a greeter-readable shared copy;
                    // bundled themes continue to use paths under backgrounds/.
                    const url = tsource.startsWith("/")
                        ? "file://" + tsource : Qt.resolvedUrl("backgrounds/" + tsource);
                    if (backgroundVideo.source.toString() !== url.toString())
                        backgroundVideo.source = url;
                }
            }

            onSourceChanged: {
                updateVideo();
            }
            Component.onCompleted: {
                updateVideo();
            }
            onStatusChanged: {
                if (status === Image.Error) {
                    if (source !== "backgrounds/default.jpg" && source !== "") {
                        source = "backgrounds/default.jpg";
                    } else if (source === "backgrounds/default.jpg") {
                        // If even default fails, show color background
                        displayColor = true;
                    }
                }
            }

            Rectangle {
                id: backgroundColor
                anchors.fill: parent
                anchors.margins: 0
                color: root.state === "lockState" && Config.lockScreenUseBackgroundColor ? Config.lockScreenBackgroundColor : root.state === "loginState" && Config.loginScreenUseBackgroundColor ? Config.loginScreenBackgroundColor : "black"
                visible: parent.displayColor || (backgroundVideo.visible && parent.placeholder.length === 0)
            }

            // TODO: This is slow af. Removing the property bindings and doing everything at startup should help.
            Video {
                id: backgroundVideo
                anchors.fill: parent
                visible: parent.isVideo && !parent.displayColor
                enabled: visible
                autoPlay: false
                loops: MediaPlayer.Infinite
                muted: true
                fillMode: {
                    if (Config.backgroundFillMode === "stretch") {
                        return VideoOutput.Stretch;
                    } else if (Config.backgroundFillMode === "fit") {
                        return VideoOutput.PreserveAspectFit;
                    } else {
                        return VideoOutput.PreserveAspectCrop;
                    }
                }

                onSourceChanged: {
                    if (source && source.toString().length > 0) {
                        Qt.callLater(backgroundVideo.play);
                    }
                }
                onPlaybackStateChanged: {
                    if (playbackState === MediaPlayer.PlayingState)
                        placeholderRelease.restart();
                }
                onErrorOccurred: function (error) {
                    placeholderRelease.stop();
                    backgroundImage.videoShowing = false;
                    if (error !== MediaPlayer.NoError && (!backgroundImage.placeholder || backgroundImage.placeholder.length === 0)) {
                        backgroundImage.displayColor = true;
                    }
                }
            }

            // PlayingState arrives before the first frame is on screen; give
            // the decoder a moment so the switch never flashes black.
            Timer {
                id: placeholderRelease
                interval: 700
                onTriggered: backgroundImage.videoShowing = backgroundVideo.playbackState === MediaPlayer.PlayingState
            }

            // Overkill, but fine...
            Component.onDestruction: {
                if (backgroundVideo) {
                    backgroundVideo.stop();
                    backgroundVideo.source = "";
                }
            }
        }
        // Background effects. The values live here (the states animate them)
        // and the MultiEffect only exists while one of them is in use:
        // otherwise it would copy the whole background, video frames
        // included, into an offscreen layer and run a shader over it on every
        // frame for no visible change. Minimal's config uses none of them.
        QtObject {
            id: backgroundEffect
            property real blurMax: 0
            property real brightness: 0
            property real saturation: 0
            readonly property bool needed: blurMax > 0 || brightness !== 0 || saturation !== 0
        }
        Loader {
            anchors.fill: parent
            active: backgroundEffect.needed
            sourceComponent: MultiEffect {
                source: backgroundImage
                blurEnabled: backgroundImage.visible && backgroundEffect.blurMax > 0
                blurMax: Math.max(0, Math.round(backgroundEffect.blurMax))
                blur: backgroundEffect.blurMax > 0 ? 1.0 : 0.0
                brightness: backgroundEffect.brightness
                saturation: backgroundEffect.saturation
                autoPaddingEnabled: false
            }
        }

        Item {
            id: screenContainer
            anchors.fill: parent
            anchors.top: parent.top

            LockScreen {
                id: lockScreen
                z: root.state === "lockState" ? 2 : 1 // Fix tooltips from the login screen showing up on top of the lock screen.
                anchors.fill: parent
                focus: root.state === "lockState"
                enabled: root.state === "lockState"
                onLoginRequested: (key_text, shift) => {
                    if (Config.lockScreenIgnoreShift && shift)
                        return;

                    if (Config.lockScreenInputKeystroke && key_text && key_text.length === 1) {
                        // Ignore enter, backspace, tab, delete and other escape sequences:
                        if (!["\b", "\n", "\r", "\t"].some(es => key_text.includes(es)) && key_text.charCodeAt(0) !== 127)
                            loginScreen.password.text = key_text;
                    }
                    root.state = "loginState";
                    loginScreen.resetFocus();
                }
            }
            LoginScreen {
                id: loginScreen
                z: root.state === "loginState" ? 2 : 1
                anchors.fill: parent
                enabled: root.state === "loginState"
                opacity: 0.0
                onClose: {
                    root.state = "lockState";
                }
            }
        }
    }
}
