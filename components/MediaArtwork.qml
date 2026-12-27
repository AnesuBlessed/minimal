import QtQuick
import QtQuick.Effects
import "../core"

Item {
    id: root

    property url artworkSource: ""
    property bool active: true
    property bool atmospheric: false
    property url shownSource: ""
    property url outgoingSource: ""
    // Cover art is displayed in small cards (230 px at most); don't decode
    // multi-megapixel album images twice during a crossfade. 256 px per
    // device pixel covers the largest card, up to 512 px on HiDPI.
    readonly property int decodeSize: atmospheric ? 128
        : Math.min(512, Math.ceil(256 * Math.max(1, Screen.devicePixelRatio || 1)))
    readonly property bool hasArtwork: shownSource.toString().length > 0
    readonly property bool ready: newImage.status === Image.Ready
        || (outgoing.visible && oldImage.status === Image.Ready)

    // Plain covers never need an effect. During playback only a crossfade
    // between two loaded backdrops needs both blur passes.
    component CoverBlur: MultiEffect {
        objectName: "media-cover-blur"
        autoPaddingEnabled: false
        blurEnabled: true
        blurMax: 32
        blur: 1.0
    }

    function startTransitionWhenReady() {
        if (outgoingSource.toString().length === 0)
            return
        if (!hasArtwork || (newImage.source.toString() === shownSource.toString()
                && (newImage.status === Image.Ready
                    || newImage.status === Image.Error)))
            transition.start()
    }

    function updateArtwork() {
        if (!active) {
            transition.stop()
            outgoingSource = ""
            shownSource = ""
            return
        }
        const next = artworkSource
        if (next.toString() === shownSource.toString())
            return
        transition.stop()
        outgoingSource = shownSource
        shownSource = next
        outgoing.opacity = 1
        incoming.opacity = outgoingSource.toString().length > 0 ? 0 : 1
        Qt.callLater(startTransitionWhenReady)
    }

    onArtworkSourceChanged: updateArtwork()
    onActiveChanged: updateArtwork()
    Component.onCompleted: updateArtwork()

    Item {
        id: outgoing
        anchors.fill: parent
        visible: root.outgoingSource.toString().length > 0
        opacity: 1

        Image {
            id: oldImage
            anchors.fill: parent
            source: root.outgoingSource
            sourceSize.width: root.decodeSize
            sourceSize.height: root.decodeSize
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: true
            layer.enabled: oldImageBlur.active
        }
        Loader {
            id: oldImageBlur
            anchors.fill: parent
            active: root.active && root.atmospheric && oldImage.status === Image.Ready
            sourceComponent: CoverBlur { source: oldImage }
        }
    }

    Item {
        id: incoming
        anchors.fill: parent
        visible: root.hasArtwork
        opacity: 1

        Image {
            id: newImage
            anchors.fill: parent
            source: root.shownSource
            sourceSize.width: root.decodeSize
            sourceSize.height: root.decodeSize
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: true
            layer.enabled: newImageBlur.active
            onStatusChanged: {
                if (status === Image.Ready || status === Image.Error)
                    root.startTransitionWhenReady()
            }
        }
        Loader {
            id: newImageBlur
            anchors.fill: parent
            active: root.active && root.atmospheric && newImage.status === Image.Ready
            sourceComponent: CoverBlur { source: newImage }
        }
    }

    ParallelAnimation {
        id: transition
        NumberAnimation {
            target: outgoing
            property: "opacity"
            to: 0
            duration: Animations.large
            easing.type: Animations.standardEase
        }
        NumberAnimation {
            target: incoming
            property: "opacity"
            to: 1
            duration: Animations.large
            easing.type: Animations.standardEase
        }
        onFinished: root.outgoingSource = ""
    }
}
