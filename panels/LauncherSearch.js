// Keep normalized strings out of the input path. Search literal terms,
// including names with punctuation, without interpreting a shell command.
function indexApps(entries, recent) {
    const rows = []
    for (const app of entries) {
        if (!app || app.noDisplay || !app.name) continue
        const name = app.name.toLowerCase()
        const key = String(app.id).replace(/\.desktop$/i, "")
        const fields = [name, key, app.genericName, (app.command || [])[0],
            ...(app.keywords || []), ...(app.categories || [])]
        rows.push({ app, key, name, fields: fields.join(" ").toLowerCase(),
            rank: recent.indexOf(key) })
    }
    rows.sort((a, b) => (a.rank < 0 ? Infinity : a.rank) - (b.rank < 0 ? Infinity : b.rank)
        || a.name.localeCompare(b.name))
    return rows
}

function search(rows, text) {
    const query = text.toLowerCase().trim()
    if (!query) return rows
    const terms = query.split(/\s+/)
    const buckets = [[], [], [], []]
    for (const row of rows) {
        if (!terms.every(term => row.fields.includes(term))) continue
        const i = row.name === query ? 0 : row.name.startsWith(query) ? 1
            : terms.every(term => row.name.includes(term)) ? 2 : 3
        buckets[i].push(row)
    }
    return buckets[0].concat(buckets[1], buckets[2], buckets[3])
}
