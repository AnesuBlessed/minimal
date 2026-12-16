import QtQuick

// Attach to a vertical Flickable/ListView to make mouse wheels and touchpads
// scroll it. At an edge, let the wheel continue to an enclosing scroll area.
WheelHandler {
    id: root

    property var scrollArea: null
    property real stepSize: 48

    target: null
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad

    function applyScroll(pixelDelta: real, angleDelta: real): bool {
        if (!scrollArea) return false
        const pixels = Number(pixelDelta)
        const angle = Number(angleDelta)
        const delta = Number.isFinite(pixels) && pixels !== 0
            ? pixels : Number.isFinite(angle) ? angle / 120 * stepSize : 0
        if (!Number.isFinite(delta) || delta === 0) return false

        const minY = Number(scrollArea.originY) || 0
        const maxY = minY + Math.max(0, Number(scrollArea.contentHeight)
            - Number(scrollArea.height))
        const previous = Number(scrollArea.contentY) || 0
        const next = Math.max(minY, Math.min(maxY, previous - delta))
        if (Math.abs(next - previous) < 0.01) return false
        scrollArea.contentY = next
        return true
    }

    onWheel: event => { event.accepted = root.applyScroll(
        event.pixelDelta.y, event.angleDelta.y) }
}
