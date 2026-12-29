import QtQuick
import Quickshell
import Quickshell.Io
import "images"

// A card keeps its original filename even when the cache contains JPEG
// bytes. Overwriting it in the same engine must invalidate Qt's pixmap.
Scope {
    id: probe
    readonly property string directory: Quickshell.env("XDG_CACHE_HOME") + "/minimal/"
    readonly property string path: directory + "thumbs/空 %23 #?.png"
    readonly property string poster: directory + "frame % #.png"
    property int revision: 0

    Image {
        id: card
        source: ManagedImages.url(probe.path, probe.revision)
        asynchronous: true
    }
    Image {
        id: clipboard
        source: ManagedImages.url(probe.directory + "clipboard-thumbs/42.png", 0)
        asynchronous: true
    }
    Image {
        id: still
        // With the provider, even a different filename here must resolve
        // to the published still. The file fallback needs its actual path.
        source: ManagedImages.publishedStill(ManagedImages.ready ? probe.path : probe.poster, probe.revision)
        asynchronous: true
        cache: false
    }
    Process {
        id: replaceStill
        command: ["mv", probe.directory + "frame-2.png", probe.poster]
        onExited: code => {
            if (code === 0)
                replace.running = true
            else
                Qt.quit()
        }
    }
    Process {
        id: replace
        command: ["mv", probe.directory + "next.jpg", probe.path]
        onExited: code => {
            if (code === 0)
                probe.revision++
            else
                Qt.quit()
        }
    }

    readonly property bool loaded: card.status === Image.Ready && clipboard.status === Image.Ready
        && still.status === Image.Ready
    onLoadedChanged: {
        if (!loaded)
            return
        if (still.implicitWidth !== (revision ? 240 : 320) || still.implicitHeight !== 180
                || clipboard.implicitWidth !== 64 || card.implicitWidth !== (revision ? 320 : 180)) {
            Qt.quit()
        } else if (!revision) {
            replaceStill.running = true
        } else {
            console.log("reloaded thumbnails via", ManagedImages.ready ? "provider" : "files")
            Qt.quit()
        }
    }
}
