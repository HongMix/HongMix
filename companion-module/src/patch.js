// HongMix's pushed state (ws /api/ws, TCP SUBSCRIBE STATE): one full state, then patches of changed leaf paths
// ("inputs.2.muted": true; array positions 0-based; null = removed). Pure, tested in test/patch.test.js.

/** Applies `patch` to `state` in place and returns it. A list that shrinks loses its removed tail. */
export function applyPatch(state, patch) {
	if (!state || typeof state !== 'object') state = {}
	const shrunk = new Set() // lists that lost something under them
	const emptied = new Set() // containers this patch removed fields from
	for (const [path, value] of Object.entries(patch ?? {})) {
		const parts = path.split('.')
		let node = state
		for (let i = 0; i < parts.length - 1; i++) {
			if (value === null && Array.isArray(node)) shrunk.add(node)
			const k = key(node, parts[i])
			let next = node[k]
			if (next === null || typeof next !== 'object') {
				if (value === null) {
					node = null // removing under something that isn't there: nothing to do
					break
				}
				next = /^\d+$/.test(parts[i + 1]) ? [] : {}
				node[k] = next
			}
			node = next
		}
		if (!node) continue
		const last = key(node, parts[parts.length - 1])
		if (value === null) {
			if (Array.isArray(node)) {
				node[last] = undefined
				shrunk.add(node)
			} else delete node[last]
			emptied.add(node)
		} else node[last] = value
	}
	// A list that got shorter: all leaves of its last entries came as null. Drop the entries this patch
	// emptied from the end (an entry that was sent empty, e.g. {}, stays: HongMix sends that as a value).
	const gone = (v) => v === undefined || (emptied.has(v) && typeof v === 'object' && Object.keys(v).length === 0)
	for (const a of [...shrunk].reverse()) {
		while (a.length && gone(a[a.length - 1])) {
			emptied.add(a)
			a.pop()
		}
		for (let i = 0; i < a.length; i++) if (a[i] === undefined) a[i] = null
	}
	return state
}

const key = (node, part) => (Array.isArray(node) && /^\d+$/.test(part) ? Number(part) : part)

/** The top-level fields a patch touches ("inputs.2.muted" → "inputs"). */
export function topFields(patch) {
	return [...new Set(Object.keys(patch ?? {}).map((p) => p.split('.')[0]))]
}
