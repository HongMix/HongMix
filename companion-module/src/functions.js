// Actions, feedbacks and variables generated from HongMix's typed function list (docs/api/functions.json,
// copied into functions-data.js) and from the shape of /api/state. Pure: no Companion API here, so
// test/functions.test.js checks it without Companion.

import FUNCTIONS from './functions-data.js'

export { FUNCTIONS }

/** Test helpers of HongMix's own test harness: never offered as buttons. */
const HIDDEN = /^(Test|Snapshot|ClickWindow|DragWindow|DismissSheet|ShowFocusApproval|BrowserEvalJS)/

/**
 * One documented name → the real function names.
 * "{Fade,Merge}" → Fade, Merge · "Transition1–4" → Transition1…4 · "Bus[A–G]Audio" → BusAAudio…BusGAudio ·
 * "SetCCGain{R,G,B,RGB}" → SetCCGainR, …
 */
export function expandName(name) {
	let m = name.match(/^(.*?)\{([^}]+)\}(.*)$/)
	if (m) return m[2].split(',').flatMap((x) => expandName(m[1] + x.trim() + m[3]))
	m = name.match(/^(.*?)\[([A-Z])[–-]([A-Z])\](.*)$/)
	if (m) {
		const out = []
		for (let c = m[2].charCodeAt(0); c <= m[3].charCodeAt(0); c++) out.push(...expandName(m[1] + String.fromCharCode(c) + m[4]))
		return out
	}
	m = name.match(/^(.*?[A-Za-z])(\d+)[–-](\d+)(.*)$/)
	if (m) {
		const out = []
		for (let n = Number(m[2]); n <= Number(m[3]); n++) out.push(...expandName(m[1] + n + m[4]))
		return out
	}
	return [name]
}

/** A stable action id from the documented name ("SetCCGain{R,G,B,RGB}" → "api_SetCCGain_R_G_B_RGB"). */
export function actionId(name) {
	return 'api_' + name.replace(/[^A-Za-z0-9]+/g, '_').replace(/^_+|_+$/g, '')
}

/** Functions the module can offer as generated actions (callable from another device, typed arguments). */
export function generatable(list = FUNCTIONS) {
	return list.filter((f) => {
		if (f.scope !== 'all' || HIDDEN.test(f.name)) return false
		// "Channel=A|B" is documented as a Value: it would go out under the wrong name and HongMix would then act on the
		// channel selected in its window. The hand-made Replay Delay actions send it right.
		if (f.args.some((a) => /^Channel=/.test(a.format ?? ''))) return false
		const names = f.args.map((a) => a.name)
		return new Set(names).size === names.length // "Value, Value" (packed lists): use "Any API function"
	})
}

/**
 * Arguments whose list in functions.json holds a word that stands for something ("N", "Type", "path", "input"):
 * offered as such, HongMix always refuses it. And PluginOff / PluginOnOff, documented without the Input they take.
 * Here, not in functions-data.js, which is a copy of the docs.
 */
const PLUGIN_INPUT = { name: 'Input', type: 'input', optional: true, format: 'or a bus in Value' }
const PLUGIN_VALUE = { name: 'Value', type: 'text', optional: false, format: '[bus,]denoise|gate|eq|comp' }
const ARGS = {
	SetTablePage: { Value: { type: 'enum', values: ['Next', 'Previous'], custom: true, format: 'or type a page number, 1 = first' } },
	GuestCallReturnVideo: { Value: { type: 'enum', values: ['program', 'preview'], custom: true, inputs: true, format: 'or an input number / name' } },
	AddInput: { Value: { type: 'text', values: undefined, format: 'Type|path or address, e.g. Browser|https://example.com' } },
}
/** The arguments of `f` as the module offers them. */
export function offeredArgs(f) {
	if (f.name === 'PluginOff' || f.name === 'PluginOnOff') return [PLUGIN_INPUT, PLUGIN_VALUE]
	return f.args.map((a) => ({ ...a, ...ARGS[f.name]?.[a.name] }))
}

const argLabel = (a) => {
	const bits = []
	if (a.format) bits.push(a.format)
	if (a.min !== undefined && a.max !== undefined) bits.push(`${a.min}–${a.max}`)
	if (a.unit) bits.push(a.unit)
	if (a.alt?.length) bits.push(`or ${a.alt.join(' / ')}`)
	return `${a.name}${bits.length ? ` (${bits.join(', ')})` : ''}${a.optional ? ' — optional' : ''}`
}

/** One Companion option per argument. Optional numbers are text, so "empty" stays possible. */
export function argOption(a, inputChoices = []) {
	const id = a.name.toLowerCase()
	const label = argLabel(a)
	switch (a.type) {
		case 'input':
			return { type: 'dropdown', id, label, choices: a.optional ? [{ id: '', label: '(none)' }, ...inputChoices] : inputChoices,
				default: a.optional ? '' : inputChoices[0]?.id ?? '1', allowCustom: true }
		case 'enum':
		case 'bool': {
			const values = a.values ?? ['On', 'Off']
			const choices = values.map((v) => ({ id: String(v), label: String(v) }))
			if (a.optional) choices.unshift({ id: '', label: '(not set)' })
			if (a.inputs) choices.push(...inputChoices)
			const field = { type: 'dropdown', id, label, choices, default: a.default !== undefined ? String(a.default) : choices[0].id }
			if (a.custom) field.allowCustom = true
			return field
		}
		case 'number':
			if (!a.optional && a.min !== undefined && a.max !== undefined) {
				return { type: 'number', id, label, min: a.min, max: a.max, step: a.step,
					default: a.default ?? Math.min(Math.max(0, a.min), a.max) }
			}
			return { type: 'textinput', id, label, default: a.default !== undefined ? String(a.default) : '', useVariables: true }
		default: // text, file, duration
			return { type: 'textinput', id, label, default: a.default !== undefined ? String(a.default) : '', useVariables: true }
	}
}

export const CONFIRM_ID = 'confirm_on_air'

/** The query parameters of one generated call; null when a dangerous function was not confirmed. */
export function callParams(f, options) {
	if (!f.safe && options[CONFIRM_ID] !== true) return null
	const q = {}
	for (const a of f.args) {
		const v = options[a.name.toLowerCase()]
		if (v === undefined || v === null || v === '') continue
		q[a.name] = String(v)
	}
	return q
}

/**
 * Generated action definitions, by id. `call(fnName, params)` sends GET /api/?Function=fnName&… .
 * Templates ("Transition1–4") get a "Function" dropdown with every variant; dangerous functions
 * (`safe: false`, e.g. RemoveInput) need the "I know this changes the show" box ticked on the button.
 */
export function generatedActions(inputChoices, call, log = () => {}, list = FUNCTIONS) {
	const defs = {}
	for (const doc of generatable(list)) {
		const f = { ...doc, args: offeredArgs(doc) }
		const variants = expandName(f.name)
		const options = []
		if (variants.length > 1) {
			options.push({ type: 'dropdown', id: 'variant', label: 'Function', choices: variants.map((v) => ({ id: v, label: v })), default: variants[0] })
		}
		for (const a of f.args) options.push(argOption(a, inputChoices))
		if (!f.safe) {
			options.push({ type: 'checkbox', id: CONFIRM_ID, label: 'Dangerous on air: tick to allow this button to run it', default: false })
		}
		defs[actionId(f.name)] = {
			name: `${f.category}: ${f.name}${f.safe ? '' : ' ⚠'}`,
			description: f.en,
			options,
			callback: async (action, context) => {
				const o = { ...action.options }
				// text options may hold $(variables)
				for (const opt of options) {
					if (opt.useVariables && typeof o[opt.id] === 'string' && o[opt.id].includes('$(') && context?.parseVariablesInString) {
						o[opt.id] = await context.parseVariablesInString(o[opt.id])
					}
				}
				const fn = variants.length > 1 ? (variants.includes(o.variant) ? o.variant : variants[0]) : f.name
				const q = callParams(f, o)
				if (!q) {
					log('warn', `${fn} not sent: it is marked dangerous on air; tick the box on the button to allow it`)
					return
				}
				return call(fn, q)
			},
		}
	}
	return defs
}

// ---------------------------------------------------------------- state paths

/** "outputs.0.running" or ["outputs", 0, "running"] → the value in `state`, or undefined. */
export function valueAt(state, path) {
	const parts = Array.isArray(path) ? path : String(path).split('.').filter((p) => p !== '')
	let v = state
	for (const p of parts) {
		if (v === null || typeof v !== 'object') return undefined
		v = v[p]
	}
	return v
}

/** Compares a state value with the text a user typed in a feedback. */
export function compare(actual, op, expected) {
	if (actual === undefined) return false
	const e = String(expected ?? '').trim()
	const num = typeof actual === 'number' || typeof actual === 'boolean'
	const a = typeof actual === 'boolean' ? String(actual) : actual
	switch (op) {
		case 'eq':
			return String(a).toLowerCase() === e.toLowerCase()
		case 'ne':
			return String(a).toLowerCase() !== e.toLowerCase()
		case 'gt':
			return num && Number(actual) > Number(e)
		case 'lt':
			return num && Number(actual) < Number(e)
		case 'truthy':
			return !!actual && actual !== 'false' && actual !== 0
		default:
			return false
	}
}

/** Input fields listed as results in functions.json (`inputs.*.muted` …) plus the booleans /api/state always has. */
export function inputStateFields(list = FUNCTIONS) {
	const s = new Set(['tally', 'muted', 'signalLost', 'loop', 'playing', 'ptzTracking'])
	for (const f of list) for (const p of f.state ?? []) {
		const m = p.match(/^inputs\.\*\.(\w+)$/)
		if (m && m[1] !== 'name' && m[1] !== 'position') s.add(m[1])
	}
	return [...s]
}

// Lists of objects whose fields become variables "<list>_<number>_<field>". `key`: the field that numbers them.
const LISTS = [
	{ list: 'inputs', prefix: 'input', key: 'number' },
	{ list: 'outputs', prefix: 'output', key: null },
	{ list: 'buses', prefix: 'bus', key: 'bus' },
	{ list: 'hyperdecks', prefix: 'hyperdeck', key: 'number' },
	{ list: 'videohubs', prefix: 'videohub', key: 'number' },
	{ list: 'features', prefix: 'feature', key: 'id' }, // 3.0.1 Turn On Features
	{ list: 'transitions', prefix: 'transition', key: 'number' },
	{ list: 'stingers', prefix: 'stinger', key: 'number' },
	{ list: 'dataSources', prefix: 'data', key: 'number' },
]
const SKIP_FIELDS = new Set(['key', 'title', 'name', 'number', 'bus'])
const safeId = (s) => String(s).replace(/[^A-Za-z0-9]+/g, '_')
const scalar = (v) => v === null || ['string', 'number', 'boolean'].includes(typeof v)
const show = (v) => (v === null || v === undefined ? '' : typeof v === 'boolean' ? String(v) : v)

/**
 * Variables taken straight from /api/state: every top-level number/text/flag (`state_<field>`) and every
 * field of inputs, outputs, buses, HyperDecks, Videohubs, transitions and stingers
 * (`input_3_volume`, `output_1_running`, `bus_A_muted`, …). Names (`input_3_name`) stay with state.js.
 */
export function stateVariables(state) {
	const defs = {}
	const values = {}
	if (!state || typeof state !== 'object') return { defs, values }
	for (const [k, v] of Object.entries(state)) {
		if (!scalar(v)) continue
		const id = `state_${safeId(k)}`
		defs[id] = { name: `State: ${k}` }
		values[id] = show(v)
	}
	for (const { list, prefix, key } of LISTS) {
		const items = state[list]
		if (!Array.isArray(items)) continue
		items.forEach((item, k) => {
			if (!item || typeof item !== 'object') return
			const n = safeId(key ? item[key] ?? k + 1 : k + 1)
			for (const [f, v] of Object.entries(item)) {
				if (!scalar(v) || SKIP_FIELDS.has(f)) continue
				const id = `${prefix}_${n}_${safeId(f)}`
				defs[id] = { name: `${prefix[0].toUpperCase() + prefix.slice(1)} ${n}: ${f}` }
				values[id] = show(v)
			}
		})
	}
	return { defs, values }
}

/** The ids of stateVariables, as one string: define the variables again only when this changes. */
export function stateVariablesKey(defs) {
	return Object.keys(defs).sort().join(',')
}

/** Paths that only move audio meters: a patch of only these doesn't need every feedback checked. */
export function onlyMeters(paths) {
	return paths.length > 0 && paths.every((p) => /(^|\.)(meterL|meterR|masterMeterL|masterMeterR)$/.test(p))
}
