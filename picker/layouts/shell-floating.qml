import Quickshell
import Quickshell.Io
import QtQuick
import Qt.labs.folderlistmodel
import Qt5Compat.GraphicalEffects
import Quickshell.Wayland
import "../theme"
import "Carousel.js" as Carousel

// Floating gallery: one straight row of wallpapers standing on a shared
// floor, each with a mirror reflection beneath it. The selection is always
// the large card in the centre; the two neighbours on each side get smaller
// with distance and never overlap. Scrolling from either side slides the
// whole row sideways, so the new selection glides into the centre instead
// of circling round. A frosted pill at the top shows the day, date and time.
//
// Seven reusable cards cover the visible row and both off-screen neighbours.
// Card and reflection share one decoded texture (same source and
// sourceSize with caching on), and the backdrop blurs at quarter resolution.
PanelWindow {
    id: main

    // Design constants target 1920x1080.
    readonly property real uiScale: Math.max(0.55, Math.min(1.35,
        Math.min(main.width / 1920, main.height / 1080)))
    // Card sizes and spacing follow the width of a 16:9 frame that fits the
    // screen, so ultrawide monitors keep the composition instead of
    // stretching it.
    readonly property real unit: Math.min(main.width, main.height * 16 / 9)
    readonly property int motion: Zn.settingsReducedMotion ? 0 : 380

    implicitHeight: Screen.height
    implicitWidth: Screen.width
    color: "transparent"

    property int position: 0
    readonly property var folderModel: Zn.shownModel
    readonly property int fileCount: folderModel ? folderModel.count : 0
    readonly property int selectedIndex: Carousel.wrap(position, fileCount)
    // Don't decode the first seven files and start the backdrop transition
    // while the picker is still finding the current wallpaper.
    readonly property var cards: didInitialSync ? Carousel.windowFor(position, fileCount) : []
    // get() doesn't notify bindings when a rename leaves count unchanged.
    property var names: []
    function refreshNames(): void {
        names = folderModel && cards
            ? cards.map(card => folderModel.get(card.row, "fileName") || "") : []
    }
    onCardsChanged: refreshNames()
    onFolderModelChanged: refreshNames()
    property bool contentRevealed: false
    property bool didInitialSync: false

    // One decode size for every tier: the centre card's. Moving a card
    // between tiers never re-decodes, and its reflection reuses the texture.
    readonly property int cardSourceW: Math.round(main.unit / 3)
    readonly property int cardSourceH: Math.round(main.unit / 3 * 9 / 16)

    readonly property var defaultVideoExtensions: ["mp4", "webm", "mov", "avi", "mkv", "gif", "m4v", "flv", "wmv", "mpeg", "mpg", "3gp"]
    readonly property var videoExtensions: (configs.video_extensions && configs.video_extensions.length > 0)
        ? configs.video_extensions
        : defaultVideoExtensions

    anchors { top: true; bottom: true; left: true; right: true }
    aboveWindows: true
    exclusionMode: "Ignore"
    exclusiveZone: 1

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    Component.onCompleted: {
        Zn.generateThumbs()
        Qt.callLater(syncSelection)
    }

    FileView {
        path: Zn.configPath
        watchChanges: true
        onFileChanged: reload()

        JsonAdapter {
            id: configs
            property int number_of_pictures
            property var video_extensions: []
        }
    }

    FileView {
        id: activeWallpaperFile
        path: Zn.currentWallpaperPath
        printErrors: false // No selection until the first wallpaper is set.
        watchChanges: false
        preload: true
        blockLoading: true
    }

    onFileCountChanged: position = Carousel.wrap(position, fileCount)
    // The two folders finish independently. A non-empty fallback kind may
    // appear briefly while the preferred kind is still being listed.
    readonly property bool selectionReady: fileCount > 0 && (contentRevealed
        || (folderModel?.status === FolderListModel.Ready
            && (Zn.shownKind === Zn.mediaKind
                || (Zn.pictureCounter.item?.status === FolderListModel.Ready
                    && Zn.videoCounter.item?.status === FolderListModel.Ready))))
    onSelectionReadyChanged: if (selectionReady && !didInitialSync) Qt.callLater(syncSelection)
    Connections {
        target: main.folderModel
        function onDataChanged(): void { main.refreshNames() }
        function onModelReset(): void { main.refreshNames() }
    }

    // Switching between pictures and videos starts at the first item.
    Connections {
        target: Zn
        function onMediaKindChanged(): void { main.didInitialSync = true }
        function onShownKindChanged(): void {
            main.position = 0
        }
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    function isVideoFile(fileName) {
        if (!fileName)
            return false
        const lower = fileName.toLowerCase()
        for (let i = 0; i < videoExtensions.length; i++) {
            if (lower.endsWith("." + videoExtensions[i]))
                return true
        }
        return false
    }

    // Videos resolve to the cached .jpg thumbnail; Image cannot play them.
    function getThumbnailSource(fileName) {
        if (!fileName)
            return ""
        let thumbnailFileName = fileName
        if (isVideoFile(fileName)) {
            const lastDot = fileName.lastIndexOf(".")
            if (lastDot > 0)
                thumbnailFileName = fileName.substring(0, lastDot) + ".jpg"
        }
        return Zn.thumbBase + encodeURIComponent(thumbnailFileName) + "?revision=" + Zn.thumbRevision
    }

    // Every card stands on this line; reflections start here.
    readonly property real floorY: main.height * 0.66

    // Row geometry: [width as a share of the 16:9 frame, horizontal centre
    // offset, opacity]. Centres are spaced by half of each pair of widths
    // plus a constant gap, so neighbours never overlap. The third card on
    // each side waits just off-screen, invisible, ready to slide in.
    function tier(offset) {
        const a = Math.abs(offset)
        const side = offset < 0 ? -1 : 1
        if (a === 0)
            return { w: 0.30, x: 0, o: 1 }
        if (a === 1)
            return { w: 0.185, x: side * 0.2605, o: 0.9 }
        if (a === 2)
            return { w: 0.115, x: side * 0.4285, o: 0.6 }
        if (a === 3)
            return { w: 0.07, x: side * 0.539, o: 0 }
        return { w: 0.07, x: side * 0.62, o: 0 }
    }

    Timer {
        id: revealFallback
        interval: 700
        running: true
        onTriggered: main.reveal()
    }

    function reveal() {
        if (contentRevealed)
            return
        contentRevealed = true
        revealFallback.stop()
        stage.forceActiveFocus()
    }

    function syncSelection(): void {
        if (!selectionReady || didInitialSync)
            return
        const activePath = String(activeWallpaperFile.text() || "").trim()
        if (activePath) {
            const url = "file://" + activePath.split("/").map(encodeURIComponent).join("/")
            const row = folderModel.indexOf(url)
            if (row >= 0)
                position = row
        }
        didInitialSync = true
    }

    function step(delta) {
        if (fileCount > 0) {
            didInitialSync = true
            position += delta % fileCount
        }
    }

    function activateCurrent() {
        if (main.fileCount === 0)
            return
        if (Zn.apply(folderModel.get(main.selectedIndex, "filePath")))
            Zn.close()
    }

    Item {
        id: contentRoot
        // Qt's software renderer cannot draw the opacity masks. Keep the
        // cards usable without allocating offscreen layers on that backend.
        readonly property bool shaders: GraphicsInfo.api !== GraphicsInfo.Software
        anchors.fill: parent
        opacity: main.contentRevealed ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        Backdrop {
            id: backdrop
            anchors.fill: parent
            source: contentRoot.shaders
                ? main.getThumbnailSource(main.names[Carousel.wrap(main.position, main.names.length)])
                : ""
            onReadyChanged: if (ready) main.reveal()
        }

        // Deepen the floor so the reflections fade into darkness, as in a
        // gallery, and keep the top calm behind the pill.
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#40000000" }
                GradientStop { position: 0.3; color: "#00000000" }
                GradientStop { position: 0.62; color: "#00000000" }
                GradientStop { position: 0.82; color: "#a6000000" }
                GradientStop { position: 1.0; color: "#f2000000" }
            }
        }

        Item {
            id: stage
            anchors.fill: parent
            focus: true

            Repeater {
                model: main.cards.length

                delegate: Item {
                    id: card

                    required property int index
                    readonly property string fileName: main.names[index] || ""
                    readonly property int offset: main.cards[index]?.offset ?? 0
                    readonly property int distance: Math.abs(offset)
                    readonly property bool isVideo: main.isVideoFile(fileName)
                    readonly property string thumb: main.getThumbnailSource(fileName)
                    // Cards wrapping from one end to the other (small
                    // libraries) jump instead of sweeping across the screen.
                    // The handler decides first, then moves the card, so the
                    // Behaviors below see the right `animate` value.
                    property int shownOffset: offset
                    property bool animate: true
                    property var spec: main.tier(offset)

                    onOffsetChanged: {
                        animate = Math.abs(offset - shownOffset) <= 2
                        shownOffset = offset
                        spec = main.tier(offset)
                    }

                    visible: opacity > 0.01
                    width: spec.w * main.unit
                    height: width * 9 / 16
                    x: main.width / 2 + spec.x * main.unit - width / 2
                    y: main.floorY - height
                    z: 100 - distance
                    opacity: spec.o

                    Behavior on x { enabled: card.animate; NumberAnimation { duration: main.motion; easing.type: Easing.OutQuart } }
                    Behavior on width { enabled: card.animate; NumberAnimation { duration: main.motion; easing.type: Easing.OutQuart } }
                    Behavior on opacity { enabled: card.animate; NumberAnimation { duration: main.motion } }

                    Loader {
                        anchors.fill: parent
                        active: card.fileName.length > 0
                        asynchronous: true
                        sourceComponent: Item {
                            // Mirror reflection: the same texture flipped
                            // below the card, fading out over its first
                            // two-thirds. Fainter for side cards; none for
                            // the cards waiting off-screen.
                            Item {
                                id: reflection
                                y: parent.height + Math.round(2 * main.uiScale)
                                width: parent.width
                                height: parent.height
                                visible: contentRoot.shaders && card.distance <= 2
                                opacity: card.distance === 0 ? 1 : (card.distance === 1 ? 0.7 : 0.45)
                                layer.enabled: visible
                                layer.effect: OpacityMask { maskSource: reflectionMask }

                                Image {
                                    anchors.fill: parent
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: true
                                    source: reflection.visible && cardImage.status === Image.Ready ? card.thumb : ""
                                    sourceSize.width: main.cardSourceW
                                    sourceSize.height: main.cardSourceH
                                    transform: Scale { yScale: -1; origin.y: reflection.height / 2 }
                                }
                            }

                            Rectangle {
                                id: reflectionMask
                                width: reflection.width
                                height: reflection.height
                                radius: Zn.radiusLarge
                                visible: false
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: "#73ffffff" }
                                    GradientStop { position: 0.35; color: "#26ffffff" }
                                    GradientStop { position: 0.7; color: "#00ffffff" }
                                }
                            }

                            Rectangle {
                                id: cardMask
                                anchors.fill: parent
                                radius: Zn.radiusLarge
                                visible: false
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: Zn.radiusLarge
                                color: Qt.alpha(Zn.text, 0.06)
                                visible: cardImage.status !== Image.Ready
                            }

                            Image {
                                id: cardImage
                                anchors.fill: parent
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                property string requested: card.thumb
                                onRequestedChanged: {
                                    retryTimer.stop()
                                    attempts = 0
                                }
                                source: retryTimer.running ? "" : requested
                                sourceSize.width: main.cardSourceW
                                sourceSize.height: main.cardSourceH
                                layer.enabled: contentRoot.shaders
                                layer.effect: OpacityMask { maskSource: cardMask }

                                // The thumbnailer may still be writing new
                                // files; retry a few times, then give up.
                                property int attempts: 0
                                onStatusChanged: {
                                    if (!contentRoot.shaders && status === Image.Ready && card.distance === 0)
                                        main.reveal()
                                    if (status === Image.Error && attempts < 3) {
                                        attempts++
                                        retryTimer.start()
                                    }
                                }

                                Timer {
                                    id: retryTimer
                                    interval: 1000
                                }
                            }

                            // Hairline rim, brighter on the selection.
                            Rectangle {
                                anchors.fill: parent
                                radius: contentRoot.shaders ? Zn.radiusLarge : 0
                                color: "transparent"
                                border.width: 1
                                border.color: Qt.alpha(Zn.text, card.distance === 0 ? 0.28 : 0.1)
                            }

                            Rectangle {
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.margins: Math.round(8 * main.uiScale)
                                visible: card.isVideo && card.distance <= 2
                                    && cardImage.status === Image.Ready
                                width: videoLabel.implicitWidth + Math.round(14 * main.uiScale)
                                height: Math.round(18 * main.uiScale)
                                radius: height / 2
                                color: "#b3000000"

                                Text {
                                    id: videoLabel
                                    anchors.centerIn: parent
                                    text: "VIDEO"
                                    color: Zn.text
                                    font.family: Zn.fontHeading
                                    font.weight: Font.DemiBold
                                    font.pixelSize: Math.max(8, Math.round(9 * main.uiScale))
                                    font.letterSpacing: 1.5
                                }
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            stage.forceActiveFocus()
                            if (card.offset === 0)
                                main.activateCurrent()
                            else
                                main.step(card.offset)
                        }
                    }
                }
            }

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                property real pending: 0
                onWheel: function (event) {
                    pending += event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x
                    while (Math.abs(pending) >= 120) {
                        main.step(pending > 0 ? -1 : 1)
                        pending -= pending > 0 ? 120 : -120
                    }
                }
            }

            Keys.onPressed: function (event) {
                if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                    Zn.toggleKind()
                    event.accepted = true
                    return
                }
                const big = configs.number_of_pictures > 0 ? configs.number_of_pictures : 5
                if (event.key === Qt.Key_L || event.key === Qt.Key_Right)
                    main.step(1)
                else if (event.key === Qt.Key_H || event.key === Qt.Key_Left)
                    main.step(-1)
                else if (event.key === Qt.Key_U || event.key === Qt.Key_PageDown)
                    main.step(big)
                else if (event.key === Qt.Key_D || event.key === Qt.Key_PageUp)
                    main.step(-big)
                else if (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                    main.activateCurrent()
                else if (event.key === Qt.Key_Escape)
                    Zn.close()
                else
                    return
                event.accepted = true
            }
        }

        // Pictures | Videos (Tab switches).
        KindSwitch {
            objectName: "picker-kind-switch"
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: Math.round(32 * main.uiScale)
            anchors.rightMargin: Math.round(32 * main.uiScale)
            uiScale: main.uiScale
            z: 300
        }

        // Frosted date pill, top centre.
        Rectangle {
            id: datePill
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: Math.round(main.height * 0.075)
            width: Math.max(Math.round(300 * main.uiScale),
                dateColumn.implicitWidth + Math.round(64 * main.uiScale))
            height: dateColumn.implicitHeight + Math.round(30 * main.uiScale)
            radius: Math.round(16 * main.uiScale)
            color: Qt.alpha(Zn.text, 0.08)
            border.width: 1
            border.color: Qt.alpha(Zn.text, 0.12)
            z: 200

            Column {
                id: dateColumn
                anchors.centerIn: parent
                spacing: Math.round(3 * main.uiScale)

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatDateTime(clock.date, "dddd").toUpperCase()
                    color: Zn.text
                    font.family: Zn.fontHeading
                    font.weight: Font.DemiBold
                    font.pixelSize: Math.round(40 * main.uiScale)
                    font.letterSpacing: Math.round(9 * main.uiScale)
                    // Tracking also pads the last letter; shift it back so
                    // the word sits optically centred.
                    leftPadding: font.letterSpacing
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatDateTime(clock.date, "dd MMM yyyy").toUpperCase()
                    color: Zn.text
                    font.family: Zn.fontHeading
                    font.weight: Font.DemiBold
                    font.pixelSize: Math.max(9, Math.round(13 * main.uiScale))
                    font.letterSpacing: 2.5
                    leftPadding: 2.5
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatDateTime(clock.date, Zn.timeFormat)
                    color: Qt.alpha(Zn.text, 0.62)
                    font.family: Zn.fontSoft
                    font.pixelSize: Math.max(9, Math.round(13 * main.uiScale))
                }
            }
        }

        Column {
            anchors.centerIn: parent
            spacing: Math.round(8 * main.uiScale)
            visible: main.folderModel?.status === FolderListModel.Ready && main.fileCount === 0

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "NO WALLPAPERS"
                color: Zn.text
                font.family: Zn.fontNumeral
                font.pixelSize: Math.round(48 * main.uiScale)
                font.letterSpacing: 2
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Add pictures or videos to ~/Pictures/Wallpapers  ·  Esc to close"
                color: Zn.muted
                font.family: Zn.fontSoft
                font.pixelSize: Math.max(10, Math.round(14 * main.uiScale))
            }
        }
    }
}
