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

        Image {
            id: backgroundImage
            anchors.fill: parent

            readonly property bool locked: root.state === "lockState"
            readonly property string selected: locked ? Config.lockScreenBackground : Config.loginScreenBackground
            readonly property bool useColor: locked ? Config.lockScreenUseBackgroundColor : Config.loginScreenUseBackgroundColor
            readonly property bool isVideo: /\.(avi|mp4|mov|mkv|m4v|webm)$/i.test(selected)
            readonly property string poster: isVideo ? Config.animatedBackgroundPlaceholder : selected
            readonly property bool showingVideo: !!videoLoader.item && videoLoader.item.hasFrame
            property bool useDefault: false
            property bool imageFailed: false
            property bool videoFailed: false

            // Minimal publishes its selection as a shared file. Bundled
            // images and videos remain relative to the theme directory.
            function mediaUrl(name) {
                if (!name)
                    return "";
                return name.startsWith("/")
                    ? "file://" + name.split("/").map(encodeURIComponent).join("/")
                    : Qt.resolvedUrl("backgrounds/" + name);
            }

            onSelectedChanged: videoFailed = false
            onPosterChanged: {
                useDefault = false;
                imageFailed = false;
            }
            source: useColor || showingVideo || imageFailed ? ""
                : mediaUrl(useDefault ? "default.jpg" : poster)
            cache: !isVideo
            mipmap: true
            fillMode: Config.backgroundFillMode === "stretch" ? Image.Stretch
                : Config.backgroundFillMode === "fit" ? Image.PreserveAspectFit
                : Image.PreserveAspectCrop
            onStatusChanged: {
                if (status !== Image.Error)
                    return;
                if (useDefault || poster === "default.jpg")
                    imageFailed = true;
                else
                    useDefault = true;
            }

            Rectangle {
                anchors.fill: parent
                visible: backgroundImage.useColor || (!backgroundImage.showingVideo
                    && (backgroundImage.imageFailed || !backgroundImage.poster))
                color: backgroundImage.useColor
                    ? (backgroundImage.locked ? Config.lockScreenBackgroundColor : Config.loginScreenBackgroundColor)
                    : "black"
            }

            // Still and solid backgrounds never construct a media player.
            // Keep one player when Lock and Login use the same video.
            Loader {
                id: videoLoader
                anchors.fill: parent
                active: backgroundImage.isVideo && !backgroundImage.useColor && !backgroundImage.videoFailed
                sourceComponent: VideoOutput {
                    id: movie
                    property bool hasFrame: false
                    opacity: hasFrame ? 1 : 0
                    fillMode: Config.backgroundFillMode === "stretch" ? VideoOutput.Stretch
                        : Config.backgroundFillMode === "fit" ? VideoOutput.PreserveAspectFit
                        : VideoOutput.PreserveAspectCrop

                    // Playback can start before there are pixels. Drop the
                    // poster and disconnect once a real frame arrives.
                    Connections {
                        target: movie.hasFrame ? null : movie.videoSink
                        function onVideoFrameChanged() {
                            if (movie.videoSink.videoSize.width > 0 && movie.videoSink.videoSize.height > 0)
                                movie.hasFrame = true;
                        }
                    }

                    MediaPlayer {
                        id: player
                        source: backgroundImage.mediaUrl(backgroundImage.selected)
                        loops: MediaPlayer.Infinite
                        videoOutput: movie
                        // The greeter is silent. Do not create an audio
                        // output or keep decoding an unused audio track.
                        onTracksChanged: {
                            if (activeAudioTrack >= 0)
                                activeAudioTrack = -1;
                        }
                        onSourceChanged: {
                            movie.hasFrame = false;
                            if (source.toString())
                                Qt.callLater(player.play);
                        }
                        onErrorOccurred: function(error) {
                            if (error !== MediaPlayer.NoError)
                                backgroundImage.videoFailed = true;
                        }
                    }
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
