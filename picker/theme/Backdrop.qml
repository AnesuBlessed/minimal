import QtQuick
import QtQuick.Effects

// Blurred, darkened copy of the selected wallpaper behind every picker
// layout, crossfading when the selection changes.
//
// Speed: the blur runs on a quarter-resolution copy that is scaled up
// afterwards. A soft wash looks the same, but decoding and every blur pass
// touch 1/16 of the pixels a full-screen MultiEffect would, which keeps
// fast scrolling smooth on low-end GPUs. Only the visible image is blurred;
// the hidden one sits behind a disabled effect until the next crossfade.
Item {
    id: root

    property url source: ""
    property real brightness: -0.22
    property real saturation: 0.1
    property int fadeDuration: 420
    readonly property bool ready: imageA.status === Image.Ready
        || imageB.status === Image.Ready

    // Which image shows the current source. Flipped on every change so the
    // old wallpaper fades out while the new one fades in.
    property bool showB: false

    // Let the window settle both dimensions before starting a decode.
    onSourceChanged: Qt.callLater(loadSource)
    function loadSource(): void {
        if (String(source) === "")
            return
        if (showB) {
            imageA.source = source
            showB = false
        } else {
            imageB.source = source
            showB = true
        }
    }

    readonly property int lowWidth: Math.max(96, Math.round(width / 4))
    readonly property int lowHeight: Math.max(54, Math.round(height / 4))

    Rectangle {
        anchors.fill: parent
        color: Zn.bg
    }

    Item {
        id: low
        width: root.lowWidth
        height: root.lowHeight
        transformOrigin: Item.TopLeft
        scale: root.width / Math.max(1, root.lowWidth)

        Image {
            id: imageA
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: false
            sourceSize: Qt.size(root.lowWidth, root.lowHeight)
        }

        Image {
            id: imageB
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: false
            sourceSize: Qt.size(root.lowWidth, root.lowHeight)
        }

        MultiEffect {
            anchors.fill: parent
            source: imageA
            visible: opacity > 0.01
            opacity: root.showB ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: root.fadeDuration; easing.type: Easing.InOutQuad } }
            blurEnabled: true
            blur: 1.0
            blurMax: 24
            brightness: root.brightness
            saturation: root.saturation
        }

        MultiEffect {
            anchors.fill: parent
            source: imageB
            visible: opacity > 0.01
            opacity: root.showB ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: root.fadeDuration; easing.type: Easing.InOutQuad } }
            blurEnabled: true
            blur: 1.0
            blurMax: 24
            brightness: root.brightness
            saturation: root.saturation
        }
    }
}
