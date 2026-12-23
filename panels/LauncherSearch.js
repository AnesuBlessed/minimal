// Keep normalized strings out of the input path. Search literal terms,
// including names with punctuation, without interpreting a shell command.
function catalog(entries) {
    const rows = []
    for (const app of entries) {
        if (!app || app.noDisplay || !app.name) continue
        const name = app.name.toLowerCase()
        const key = String(app.id).replace(/\.desktop$/i, "")
        const fields = [name, key, app.genericName, (app.command || [])[0],
            ...(app.keywords || []), ...(app.categories || [])]
        rows.push({ app, key, name, fields: fields.join(" ").toLowerCase() })
    }
    rows.sort((a, b) => a.name.localeCompare(b.name))
    return rows
}

// Launching an app only changes the order, never rebuilds the desktop index.
function order(rows, recent) {
    if (!recent.length) return rows
    const ranks = new Map()
    for (let i = 0; i < recent.length; ++i)
        if (!ranks.has(recent[i])) ranks.set(recent[i], i)
    const first = []
    const rest = []
    for (const row of rows) {
        if (ranks.has(row.key)) first.push(row)
        else rest.push(row)
    }
    first.sort((a, b) => ranks.get(a.key) - ranks.get(b.key))
    return first.concat(rest)
}

function search(rows, text) {
    const query = text.toLowerCase().trim()
    if (!query) return rows
    const terms = query.split(/\s+/)
    const buckets = [[], [], [], []]
    for (const row of rows) {
        let match = true
        let inName = true
        for (const term of terms) {
            if (row.name.includes(term)) continue
            if (!row.fields.includes(term)) { match = false; break }
            inName = false
        }
        if (!match) continue
        const i = row.name === query ? 0 : row.name.startsWith(query) ? 1 : inName ? 2 : 3
        buckets[i].push(row)
    }
    return buckets[0].concat(buckets[1], buckets[2], buckets[3])
}
