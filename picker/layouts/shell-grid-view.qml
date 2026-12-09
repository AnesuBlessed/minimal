import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import Qt5Compat.GraphicalEffects
import Qt.labs.folderlistmodel
import Quickshell.Wayland
import "../theme"

PanelWindow {
    id: main

    // Responsive: design constants target 1920x1080.
    readonly property real uiScale: Math.max(0.55, Math.min(1.35,
        Math.min(main.width / 1920, main.height / 1080)))
    implicitHeight: Screen.height
    implicitWidth: Screen.width
    // Transparent surface; the dark backdrop is an inner Rectangle that
    // fades in with the rest of the content, so the user never sees an
    // empty dark panel before the images are ready.
    color: "transparent"

    property string currentImagePath: ""
    property string appliedWallpaperPath: ""
    property bool bgToggle: false
    property int selectedIndex: 0

    // Reveal state: false until the first background image is decoded.
    property bool contentRevealed: false

    // Grid Layout Settings
    property real leftPanelWidth: width * 0.40
    property int gridColumns: 3
    property real gridOuterMargin: 32
    property real cellW: Math.floor((leftPanelWidth - (gridOuterMargin * 2)) / gridColumns)
    property real cellH: cellW * (9/16)

    readonly property var defaultVideoExtensions: ["mp4", "webm", "mov", "avi", "mkv", "gif", "m4v", "flv", "wmv", "mpeg", "3gp"]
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
    }

    // Any background image becoming Ready reveals the panel.
    // Called when the backdrop's first image is decoded.
    function maybeReveal() {
        if (!contentRevealed) {
            contentRevealed = true
            revealFallback.stop()
            leftPanel.forceActiveFocus()
        }
    }

    // Safety net: if the background never reports Ready (missing file,
    // decoder issue), still show the picker so it isn't stuck invisible.
    Timer {
        id: revealFallback
        interval: 500
        repeat: false
        running: true
        onTriggered: main.maybeReveal()
    }

    FileView {
        path: Zn.configPath
        watchChanges: true
        onFileChanged: reload()

        JsonAdapter {
            id: configs
            property string wallpaper_path
            property string cache_path
            property int number_of_pictures
            property string border_color
            property var video_extensions: []
        }
    }

    FileView {
        id: activeWallpaperFile
        path: Zn.currentWallpaperPath
        watchChanges: false
        preload: true
        blockLoading: true
    }

    FolderListModel {
        id: folderModel
        folder: Zn.wallpaperFolder
        showDirs: false
        // Pictures or videos, never both (Zn.shownKind).
        nameFilters: Zn.shownFilters
        sortField: FolderListModel.Name
        onCountChanged: {
            if (count > 0 && selectedIndex >= count) selectedIndex = 0
            initTimer.restart()
        }
    }

    // Switching between pictures and videos starts at the first item.
    Connections {
        target: Zn
        function onShownKindChanged(): void {
            main.selectedIndex = 0
        }
    }

    function isVideoFile(fileName) {
        if (!fileName) return false;
        const lower = fileName.toLowerCase();
        for (let i = 0; i < videoExtensions.length; i++) {
            if (lower.endsWith("." + videoExtensions[i])) return true;
        }
        return false;
    }

    function normalizedPath(rawPath) {
        let p = rawPath.replace("~", Quickshell.env("HOME"))
        if (!p.endsWith("/")) p += "/"
        return p
    }

    function getThumbnailSource(fileName) {
        if (!fileName) return "";
        let thumbnailFileName = fileName;
        if (isVideoFile(fileName)) {
            const lastDot = fileName.lastIndexOf(".");
            if (lastDot > 0) {
                thumbnailFileName = fileName.substring(0, lastDot) + ".jpg";
            }
        }
        return Zn.thumbBase + thumbnailFileName;
    }

    function getVideoPreviewSource(fileName) {
        if (!fileName) return "";
        const lastDot = fileName.lastIndexOf(".");
        let baseName = fileName;
        if (lastDot > 0) baseName = fileName.substring(0, lastDot);
        return Zn.thumbBase + baseName + ".hq.jpg";
    }

    function getFullQualitySource(fileName) {
        if (!fileName) return "";
        if (isVideoFile(fileName)) return getVideoPreviewSource(fileName);
        return Zn.wallpaperBase + fileName;
    }

    // --- INITIAL SYNC LOGIC ---
    property bool didInitialSync: false
    Timer {
        id: initTimer
        interval: 50
        repeat: false
        onTriggered: {
            if (folderModel.count === 0) return

            if (!didInitialSync) {
                didInitialSync = true
                let rawText = ""
                try {
                    rawText = activeWallpaperFile.text
                    if (typeof rawText === "function") {
                        rawText = activeWallpaperFile.text()
                    }
                } catch (e) { rawText = "" }
                let activePath = (rawText ? rawText : "").trim()

                let activeFileName = ""
                if (activePath.length > 0) {
                    const slash = activePath.lastIndexOf("/")
                    if (slash >= 0) activeFileName = activePath.substring(slash + 1)
                }
                if (activeFileName.length > 0 && isVideoFile(activeFileName)) {
                    main.appliedWallpaperPath = getVideoPreviewSource(activeFileName)
                } else {
                    main.appliedWallpaperPath = "file://" + activePath
                }

                if (activePath.length > 0) {
                    for (let i = 0; i < folderModel.count; i++) {
                        if (folderModel.get(i, "filePath") === activePath) {
                            main.selectedIndex = i
                            wallpaperGrid.currentIndex = i
                            wallpaperGrid.positionViewAtIndex(i, GridView.Beginning)
                            break
                        }
                    }
                }
            }
            updateViews()
        }
    }

    function updateViews() {
        if (folderModel.count === 0) return
        const fileName = folderModel.get(main.selectedIndex, "fileName")
        const fullPath = getFullQualitySource(fileName)

        currentImagePath = fullPath
        // The blurred wash and the two crossfade previews only ever display
        // a panel-sized image. Feeding them the original decodes a 4K bitmap
        // (33 MB RGBA) into the shell's pixmap cache, which survives close.
        // `currentImagePath` keeps the original for Zn.apply().
        const previewPath = isVideoFile(fileName)
            ? getVideoPreviewSource(fileName) : getThumbnailSource(fileName)
        backdrop.source = previewPath
        if (!bgToggle) {
            previewImageB.source = previewPath
            bgToggle = true
        } else {
            previewImageA.source = previewPath
            bgToggle = false
        }
    }

    // -----------------------------------------------------
    // CONTENT ROOT
    // Everything visible lives inside this Item. Its opacity is 0
    // until the first background image is Ready, then it fades in as
    // a single unit. That removes the "black screen then images pop
    // in" sequence and hides any late-loading preview boxes.
    // -----------------------------------------------------
    Item {
        id: contentRoot
        anchors.fill: parent
        opacity: main.contentRevealed ? 1.0 : 0.0
        Behavior on opacity {
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
        }

        // Dark backdrop that replaces the panel's own color, so it
        // fades in together with the images instead of being painted
        // instantly on open.
        Rectangle {
            anchors.fill: parent
            color: Zn.bg
            z: -1
        }

        // -----------------------------------------------------
        // 1. BLURRED BACKGROUND
        // -----------------------------------------------------
        Item {
            anchors.fill: parent
            z: 0

            Backdrop {
                id: backdrop
                anchors.fill: parent
                brightness: -0.35
                saturation: 0.15
                onReadyChanged: if (ready) main.maybeReveal()
            }

            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#22000000" }
                    GradientStop { position: 1.0; color: "#cc000000" }
                }
            }
        }

        // -----------------------------------------------------
        // 2. LEFT PANEL (Grid & Key Handlers)
        // -----------------------------------------------------
        Rectangle {
            id: leftPanel
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: main.leftPanelWidth
            color: Qt.alpha(Zn.bg, 0.55) 
            z: 10
            focus: true
            
            Rectangle {
                anchors.left: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 40
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "#99000000" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
            }
            
            Rectangle {
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 1
                color: Qt.alpha(Zn.text, 0.1)
            }

            GridView {
                id: wallpaperGrid
                anchors.fill: parent
                anchors.margins: main.gridOuterMargin
                
                cellWidth: main.cellW
                cellHeight: main.cellH
                
                model: folderModel
                currentIndex: main.selectedIndex
                clip: true
                interactive: true

                delegate: Item {
                    width: wallpaperGrid.cellWidth
                    height: wallpaperGrid.cellHeight
                    property bool isSelected: index === main.selectedIndex
                    property string safeFileName: typeof fileName !== "undefined" ? fileName : folderModel.get(index, "fileName")
                    property bool isVideo: main.isVideoFile(safeFileName)

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 8 * main.uiScale
                        radius: Zn.radiusMedium
                        color: Zn.bg
                        
                        border.width: isSelected ? 1 : 0
                        border.color: isSelected ? Zn.accent : "transparent"
                        antialiasing: true

                        Rectangle {
                            id: gridMask
                            anchors.fill: parent
                            radius: Zn.radiusMedium
                            antialiasing: true
                            visible: false
                        }

                        Image {
                            id: gridImg
                            anchors.fill: parent
                            layer.enabled: true
                            layer.smooth: true
                            layer.effect: OpacityMask { maskSource: gridMask }
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                            source: main.getThumbnailSource(safeFileName)
                            sourceSize.width: wallpaperGrid.cellWidth * 1.5
                            sourceSize.height: wallpaperGrid.cellHeight * 1.5
                        }

                        Text {
                            anchors.centerIn: parent
                            text: gridImg.status === Image.Error ? "Unavailable" : ""
                            color: Zn.muted
                            font.family: Zn.fontSoft
                            font.pixelSize: Math.max(10, Math.round(12 * main.uiScale))
                            visible: gridImg.status !== Image.Ready
                        }

                        Rectangle {
                            anchors.fill: parent
                            color: "black"
                            radius: Zn.radiusMedium
                            antialiasing: true
                            opacity: isSelected ? 0.0 : 0.10
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: Zn.radiusMedium
                            color: "transparent"
                            antialiasing: true
                            border.width: isSelected ? 1 : 0
                            border.color: isSelected ? Zn.accent : "transparent"
                        }

                        Rectangle {
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.margins: 8 * main.uiScale
                            width: 42 * main.uiScale
                            height: 16 * main.uiScale
                            radius: 3
                            color: "#cc000000"
                            border.width: 1
                            border.color: Qt.alpha(Zn.text, 0.27)
                            z: 20
                            visible: isVideo && gridImg.status === Image.Ready

                            Text {
                                anchors.centerIn: parent
                                text: "VIDEO"
                                color: Zn.accent
                                font.family: Zn.fontHeading
                                font.pixelSize: 8
                                font.weight: Font.DemiBold
                                font.letterSpacing: 1
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            main.selectedIndex = index
                            leftPanel.forceActiveFocus()
                            updateViews()
                        }
                        onDoubleClicked: {
                            main.selectedIndex = index
                            main.activateCurrent()
                        }
                    }
                }
            }

            Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                    Zn.toggleKind()
                    event.accepted = true
                    return
                }
                let nextIndex = main.selectedIndex;
                
                if (event.key === Qt.Key_Right || event.key === Qt.Key_L) {
                    nextIndex++;
                } else if (event.key === Qt.Key_Left || event.key === Qt.Key_H) {
                    nextIndex--;
                } else if (event.key === Qt.Key_Down || event.key === Qt.Key_J) {
                    nextIndex += main.gridColumns;
                } else if (event.key === Qt.Key_Up || event.key === Qt.Key_K) {
                    nextIndex -= main.gridColumns;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Space) {
                    main.activateCurrent();
                    event.accepted = true; return;
                } else if (event.key === Qt.Key_Escape) {
                    Zn.close();
                    event.accepted = true; return;
                } else { return; }
                
                if (nextIndex >= 0 && nextIndex < folderModel.count) {
                    main.selectedIndex = nextIndex;
                    wallpaperGrid.currentIndex = nextIndex;
                    wallpaperGrid.positionViewAtIndex(nextIndex, GridView.Contain);
                    updateViews();
                }
                event.accepted = true;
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

        // -----------------------------------------------------
        // 3. RIGHT PANEL (Current vs New View)
        // -----------------------------------------------------
        Item {
            id: rightPanel
            anchors.left: leftPanel.right
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            z: 5

            Column {
                anchors.centerIn: parent
                spacing: 32 * main.uiScale

                Column {
                    spacing: 12 * main.uiScale
                    
                    Text {
                        text: "CURRENTLY ACTIVE"
                        color: Zn.accent
                        font.family: Zn.fontHeading
                        font.pixelSize: Math.max(9, Math.round(12 * main.uiScale))
                        font.letterSpacing: 3
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        property real w: rightPanel.width * 0.40
                        width: w
                        height: w * (9/16)
                        radius: Zn.radiusLarge
                        color: Zn.bg
                        border.width: 1
                        border.color: Qt.alpha(Zn.text, 0.2)
                        clip: true

                        Image {
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            source: main.appliedWallpaperPath
                            sourceSize.width: Math.max(1, Math.round(width))
                            sourceSize.height: Math.max(1, Math.round(height))
                        }
                    }
                }

                Column {
                    spacing: 12 * main.uiScale

                    Text {
                        text: "NEW SELECTION"
                        color: Zn.text
                        font.family: Zn.fontHeading
                        font.pixelSize: Math.max(9, Math.round(12 * main.uiScale))
                        font.letterSpacing: 3
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        id: newSelectionBox
                        property real w: rightPanel.width * 0.80
                        width: w
                        height: w * (9/16)
                        radius: Zn.radiusLarge
                        color: Zn.bg
                        border.width: 1
                        border.color: Qt.alpha(Zn.text, 0.27)
                        clip: true

                        layer.enabled: true
                        layer.effect: MultiEffect {
                            shadowEnabled: true
                            shadowColor: "#000000"
                            shadowOpacity: 0.6
                            shadowBlur: 1.5
                            shadowVerticalOffset: 12
                        }

                        Image {
                            id: previewImageA
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: Math.max(1, Math.round(width))
                            sourceSize.height: Math.max(1, Math.round(height))
                            opacity: bgToggle ? 0.0 : 1.0
                            Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.InOutQuad } }
                        }
                        Image {
                            id: previewImageB
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: Math.max(1, Math.round(width))
                            sourceSize.height: Math.max(1, Math.round(height))
                            opacity: bgToggle ? 1.0 : 0.0
                            Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.InOutQuad } }
                        }
                    }

                    Item {
                        width: newSelectionBox.w
                        height: 22

                        Text {
                            anchors.left: parent.left
                            width: parent.width
                            text: folderModel.count > 0 ? folderModel.get(main.selectedIndex, "fileName") : ""
                            color: Zn.text
                            elide: Text.ElideRight
                            rightPadding: hintText.implicitWidth + 12
                            font.family: Zn.fontSoft
                            font.pixelSize: Math.max(11, Math.round(15 * main.uiScale))
                        }
                        Text {
                            anchors.right: parent.right
                            id: hintText
                            text: (Zn.pictureCount > 0 && Zn.videoCount > 0 ? "Tab for pictures / videos  ·  " : "")
                                + "Enter to apply  ·  Esc to close"
                            color: Zn.muted
                            font.family: Zn.fontSoft
                            font.pixelSize: Math.max(10, Math.round(12 * main.uiScale))
                        }
                    }
                }
            }
        }
    }

    function activateCurrent() {
        if (folderModel.count === 0) return
        const filePath = folderModel.get(main.selectedIndex, "filePath")
        Zn.apply(filePath)
        Zn.close()
    }
}
