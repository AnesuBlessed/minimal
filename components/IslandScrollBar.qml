import QtQuick
import QtQuick.Templates as T
import "../core"

// Use Qt's attached scroll behaviour directly. The Island supplies the
// whole appearance, so neither page needs to load the Controls style.
T.ScrollBar {
    width: 6
    padding: 1
    minimumSize: Math.min(1, width / Math.max(1, height))
    visible: size > 0 && size < 1
    contentItem: Rectangle {
        radius: 2
        color: Qt.alpha(Theme.surfaceVariantText, 0.35)
    }
}
