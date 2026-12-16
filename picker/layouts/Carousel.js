// Keep the same delegate for an image while it moves across the stage.
// Advance the cursor without wrapping it at the library boundary: slot 0
// follows slot 6 even when the file count isn't a multiple of seven.
function wrap(position, count) {
    return count > 0 ? ((position % count) + count) % count : 0
}

function windowFor(position, count) {
    const size = Math.min(7, count)
    const center = wrap(position, size)
    const cards = []
    for (let slot = 0; slot < size; ++slot) {
        let offset = slot - center
        if (offset > size / 2) offset -= size
        if (offset < -size / 2) offset += size
        cards.push({ offset, row: wrap(position + offset, count) })
    }
    return cards
}
