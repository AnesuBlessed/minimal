pragma Singleton
import QtQml
import Quickshell

QtObject {
    id: root
    readonly property string cache: (Quickshell.env("XDG_CACHE_HOME")
        || (Quickshell.env("HOME") + "/.cache")) + "/minimal/"
    readonly property string repo: Quickshell.env("MINIMAL_ROOT")
        || String(Quickshell.shellDir).replace(/\/picker\/?$/, "")
    // Use a real file URL so Qt can resolve the adjacent native plugin.
    // This singleton is first touched when a cached picture is requested.
    readonly property Component backend: Qt.createComponent(
        fileUrl(repo + "/native/Images.qml"))
    readonly property bool ready: backend && backend.status === Component.Ready

    function fileUrl(path: string): string {
        return "file://" + path.split("/").map(encodeURIComponent).join("/")
    }

    // The native reader resolves the published still from the same state
    // marker. Only the ordinary file loader needs the actual filename.
    function publishedStill(path: string, revision: int): string {
        if (!path)
            return ""
        return ready ? "image://minimal-cache/" + revision + "/current"
            : fileUrl(path) + "?revision=" + revision
    }

    function url(path: string, revision: int): string {
        if (!path)
            return ""
        if (ready && path.startsWith(cache)) {
            const relative = path.slice(cache.length).split("/").map(encodeURIComponent).join("/")
            return "image://minimal-cache/" + revision + "/" + relative
        }
        return fileUrl(path) + "?revision=" + revision
    }
}
