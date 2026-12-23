import QtQuick

// Views may overlap during a transition or appear on several displays.
QtObject {
    required property bool active
    property bool counted: false
    function update(): void {
        if (active === counted) return
        counted = active
        MediaService.positionUsers += counted ? 1 : -1
        if (counted && !MediaService.playing) MediaService.refreshPosition()
    }
    Component.onCompleted: update()
    onActiveChanged: update()
    Component.onDestruction: if (counted) MediaService.positionUsers--
}
