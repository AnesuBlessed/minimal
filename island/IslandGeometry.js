.pragma library

// Screen geometry is in device-independent pixels. Never enlarge beyond the
// user's chosen scale; only reduce the expanded panel when it would not fit.
function fitExpanded(preferred, contentWidth, contentHeight, availableWidth, availableHeight) {
    if (!Number.isFinite(preferred) || preferred <= 0) return 1
    let result = preferred
    if (Number.isFinite(availableWidth) && availableWidth > 0 && contentWidth > 0)
        result = Math.min(result, Math.max(1, availableWidth) / contentWidth)
    if (Number.isFinite(availableHeight) && availableHeight > 0 && contentHeight > 0)
        result = Math.min(result, Math.max(1, availableHeight) / contentHeight)
    return result
}
