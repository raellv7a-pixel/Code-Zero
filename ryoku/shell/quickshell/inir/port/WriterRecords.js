// Shared by the pinned sidebar owners and the Style-X writer IPC endpoint.
function uuid() {
    return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, c => {
        const digit = Math.floor(Math.random() * 16)
        return (c === 'x' ? digit : (digit & 3) | 8).toString(16)
    })
}

function documentId(value) {
    return typeof value === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)
        && !/^0{8}-0{4}-0{4}-0{4}-0{12}$/.test(value)
}

function identify(record, numericId = false) {
    const result = Object.assign({}, record)
    if (!numericId && !documentId(result.id)) result.id = uuid()
    if (!Number.isSafeInteger(result.rev) || result.rev < 1) result.rev = 1
    return result
}

function revise(record, changes) {
    for (const key of Object.keys(changes)) {
        if (record[key] !== changes[key]) return Object.assign({}, record, changes, { rev: record.rev + 1 })
    }
    return record
}

function reviseEvent(record, changes) {
    if (changes.dateTime !== undefined && changes.dateTime !== record.dateTime
        && Date.parse(changes.dateTime) !== Date.parse(record.dateTime)) {
        changes = Object.assign({}, changes, { notified: false, reminderNotified: false })
    }
    return revise(record, changes)
}

// Older mirrors have no identity marker. Recover exact matches one-to-one,
// preferring unchanged checkbox state; never guess that unrelated rows are edits.
function reconcileTasks(previous, parsed) {
    const remaining = new Map(previous.map(row => [row.id, row]))
    const matches = parsed.map(row => {
        const old = remaining.get(row.id)
        if (old) remaining.delete(row.id)
        return old
    })
    for (const sameState of [true, false]) {
        parsed.forEach((row, index) => {
            if (matches[index] || row.id) return
            for (const old of remaining.values()) {
                if (old.content.trim() === row.content && (!sameState || old.done === row.done)) {
                    matches[index] = old
                    remaining.delete(old.id)
                    break
                }
            }
        })
    }
    return parsed.map((row, index) => {
        const changes = { content: row.content, done: row.done }
        return matches[index] ? revise(matches[index], changes) : identify(changes)
    })
}

function fieldsFor(kind, input, creating) {
    const fields = {}
    const allowed = {
        note: ['title', 'text'],
        task: ['content', 'done', 'due', 'document', 'excerpt'],
        event: ['title', 'dateTime', 'description', 'category', 'priority', 'reminderMinutes', 'recurrence', 'document', 'task']
    }
    for (const key of allowed[kind]) {
        if (!Object.prototype.hasOwnProperty.call(input, key)) continue
        let value = input[key]
        switch (key) {
        case 'done':
            if (typeof value !== 'boolean') throw new Error('Invalid completion state')
            break
        case 'reminderMinutes':
            if (!Number.isInteger(value) || value < 0 || value > 10080) throw new Error('Invalid reminder interval')
            break
        default:
            if (typeof value !== 'string') throw new Error('Invalid ' + key)
            if (key === 'document' || key === 'task') {
                if (value && !documentId(value)) throw new Error('Invalid ' + key + ' ID')
                value = value.toLowerCase()
            } else if (key === 'dateTime' || (key === 'due' && value)) {
                if (!/^\d{4}-\d\d-\d\dT\d\d:\d\d(?::\d\d(?:\.\d{1,3})?)?(?:Z|[+-]\d\d:\d\d)?$/.test(value)
                    || !Number.isFinite(Date.parse(value))) throw new Error('Invalid ' + key)
                value = new Date(value).toISOString()
            } else if (key === 'recurrence' && !['none', 'daily', 'weekly', 'monthly', 'yearly'].includes(value)) {
                throw new Error('Invalid recurrence')
            } else if (key === 'content') {
                value = value.trim()
                if (!value || /[\r\n]/.test(value)) throw new Error('Task must be one nonempty line')
            }
        }
        fields[key] = value
    }
    if (creating && kind === 'task' && !fields.content) throw new Error('Task content is required')
    if (kind === 'event' && ((creating || fields.title !== undefined) && !fields.title?.trim()))
        throw new Error('Event title is required')
    if (creating && kind === 'event' && !fields.dateTime) throw new Error('Event date and time are required')
    return fields
}

function mutate(kind, action, input, rows, create, commit) {
    if (!input || typeof input !== 'object' || Array.isArray(input)) throw new Error('Invalid fields')
    const index = action === 'create' ? -1 : rows.findIndex(row => String(row.id) === String(input.id))
    if (action !== 'create') {
        if (index < 0) throw new Error('Item no longer exists')
        if (rows[index].rev !== input.rev) throw new Error('Item changed; reload before editing')
    }
    const next = rows.slice()
    let item
    if (action === 'delete') {
        item = next.splice(index, 1)[0]
    } else {
        const fields = fieldsFor(kind, input, action === 'create')
        if (action === 'create') {
            item = create(fields)
            next.push(item)
        } else {
            const old = rows[index]
            item = kind === 'event' ? reviseEvent(old, fields) : revise(old, fields)
            if (item === old) return old
            next[index] = item
        }
    }
    if (!commit(next, action, item)) throw new Error('Could not save ' + kind)
    return item
}
