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
    onLoadedChanged: {
        if (!loaded)
            return
        if (clipboard.implicitWidth !== 64 || card.implicitWidth !== (revision ? 320 : 180)) {
            Qt.quit()
        } else if (!revision) {
            replace.running = true
        } else {
            console.log("reloaded thumbnails via", ManagedImages.ready ? "provider" : "files")
            Qt.quit()
        }
    }
}
