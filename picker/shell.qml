import Quickshell
import QtQuick

// Standalone wallpaper picker: the fallback `minimal-native ctl toggle picker` uses
// when the desktop shell is not running (or does not answer on its socket).
// The desktop shell normally hosts the same PickerHost itself. Both reuse the
// hyprquickpaper layouts (ported to the Minimal palette) and the shell's
// native backend, so applying a wallpaper updates the whole desktop exactly
// like the in-shell wallpaper page.
Scope {
    PickerHost {
        open: true
        onClosed: Qt.quit()
    }
}
