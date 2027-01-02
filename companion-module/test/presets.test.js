import { test } from 'node:test'
import assert from 'node:assert/strict'
import { noBreak, presetDefinitions } from '../src/presets.js'
import { variableDefinitions, variableValues } from '../src/state.js'
import { actionDefinitions } from '../src/actions.js'
import { feedbackDefinitions } from '../src/feedbacks.js'

const state = { inputs: [{ number: 1, name: 'Cam 1' }, { number: 2, name: 'Cam 2' }] }

test('ME 2 preset page: 32 buttons, every action and feedback exists', () => {
	const { structure, presets } = presetDefinitions(state)
	const page = structure.find((s) => s.id === 'me2')
	assert.ok(page)
	const ids = page.definitions.flatMap((d) => d.presets)
	assert.equal(ids.length, 32)
	assert.equal(new Set(ids).size, 32)
	const actions = actionDefinitions(state, async () => {}, null, () => {})
	const feedbacks = feedbackDefinitions({ state })
	for (const id of ids) {
		const p = presets[id]
		assert.ok(p, id)
		for (const a of p.steps[0].down) assert.ok(actions[a.actionId], `${id}: action ${a.actionId}`)
		for (const f of p.feedbacks) assert.ok(feedbacks[f.feedbackId], `${id}: feedback ${f.feedbackId}`)
	}
})

test('ME 2 actions send Mix=1 or their own function', async () => {
	const sent = []
	const a = actionDefinitions(state, async (fn, p) => sent.push([fn, p]), null, () => {})
	await a.me2_preview_input.callback({ options: { input: '2' } })
	await a.me2_cut.callback({ options: {} })
	await a.me2_auto.callback({ options: {} })
	await a.me2_overlay.callback({ options: { channel: '3', input: '' } })
	await a.master_ftb.callback({ options: {} })
	await a.me2_onoff.callback({ options: { mode: 'ME2Off' } })
	assert.deepEqual(sent, [
		['PreviewInput', { input: '2', Mix: 1 }],
		['Cut', { Mix: 1 }],
		['Fade', { Mix: 1 }],
		['OverlayInput3Last', { Mix: 1 }],
		['MasterFadeToBlack', {}],
		['ME2Off', undefined],
	])
})

test('ME 2 Auto runs the effect set on ME 2, on the Preview HongMix has now', async () => {
	const sent = []
	let now = { ...state, me2: { on: true, preview: 2, effect: 'Wipe', duration: 700 } }
	const a = actionDefinitions(state, async (fn, p) => sent.push([fn, p]), null, () => {}, () => now)
	const press = async () => {
		await a.me2_auto.callback({ options: {} })
		return sent.pop()
	}
	// no Input: the module's idea of the Preview may be late; no Duration: ME 2's own
	assert.deepEqual(await press(), ['Wipe', { Mix: 1 }])
	now = { ...state, me2: { on: true, effect: 'CrossZoom' } }
	assert.deepEqual(await press(), ['CrossZoom', { Mix: 1 }], 'changed after the button was made')
	for (const me2 of [undefined, { on: false }, { on: true, effect: 'FadeToBlack' }, { on: true, effect: 'New' }]) {
		now = { ...state, me2 }
		assert.deepEqual(await press(), ['Fade', { Mix: 1 }], JSON.stringify(me2))
	}
	now = null
	assert.deepEqual(await press(), ['Fade', { Mix: 1 }], 'not connected')
})

test('Data preset page: every action and feedback exists, row actions send the source name', async () => {
	const { structure, presets } = presetDefinitions(state)
	const page = structure.find((s) => s.id === 'data')
	assert.ok(page)
	const ids = page.definitions.flatMap((d) => d.presets)
	assert.equal(ids.length, 4)
	const sent = []
	const actions = actionDefinitions(state, async (fn, p) => sent.push([fn, p]), async (fn, p) => sent.push([fn, p]), () => {})
	const feedbacks = feedbackDefinitions({ state })
	for (const id of ids) {
		const p = presets[id]
		assert.ok(p, id)
		for (const a of p.steps[0].down) assert.ok(actions[a.actionId], `${id}: action ${a.actionId}`)
		for (const f of p.feedbacks) assert.ok(feedbacks[f.feedbackId], `${id}: feedback ${f.feedbackId}`)
	}
	await actions.api_DataSourceNextRow.callback({ options: { value: 'Players' } })
	await actions.api_DataSourceRefresh.callback({ options: { value: '' } })
	await actions.api_TitleNextRow.callback({ options: { input: '3' } })
	assert.deepEqual(sent, [
		['DataSourceNextRow', { Value: 'Players' }],
		['DataSourceRefresh', {}],
		['TitleNextRow', { Input: '3' }],
	])
})

test('Macro Panel (3.0.2): a plain button per key, down and up', async () => {
	const { structure, presets } = presetDefinitions(null)
	const t = structure.find((s) => s.id === 'macros').definitions[0]
	assert.deepEqual([t.templateValues.length, t.templateValues[15].value], [32, 16])
	const sent = []
	const actions = actionDefinitions(null, async (fn, p) => sent.push([fn, p]), null, () => {})
	const { down, up } = presets.macro_key.steps[0]
	for (const a of [down[0], up[0]]) await actions[a.actionId].callback({ options: { ...a.options, page: 2, key: 7 } })
	assert.deepEqual(sent.map(([f, q]) => [f, q.value]), [['MacroPanelOn', '2/7'], ['MacroPanelOff', '2/7']])
	assert.ok(Number(sent[1][1].duration) < 400, 'up says how long the button was down')
})

test('Macro Panel: a slow answer to down never lets up overtake it, and the held time stays the real one', async () => {
	const sent = []
	const actions = actionDefinitions(null, async (fn, q) => { if (fn === 'MacroPanelOn') await new Promise((r) => setTimeout(r, 700)); sent.push([fn, q]) }, null, () => {})
	const press = (mode) => actions.macro_press.callback({ options: { page: 1, key: 4, mode } })
	press('MacroPanelOn')
	await press('MacroPanelOff')
	assert.deepEqual(sent.map(([f]) => f), ['MacroPanelOn', 'MacroPanelOff'])
	assert.ok(Number(sent[1][1].duration) < 400)
})

test('Macro Panel: a press that waited too long is dropped, letting go is always sent and tried twice', async () => {
	const sent = []
	let first = true
	const actions = actionDefinitions(null, async (fn, q) => {
		sent.push([fn, q.value])
		if (first) { first = false; await new Promise((r) => setTimeout(r, 1200)) }
		return fn !== 'MacroPanelOff'
	}, null, () => {})
	const press = (key, mode) => actions.macro_press.callback({ options: { page: 1, key, mode } })
	const all = [press(5, 'MacroPress'), press(5, 'MacroPress'), press(5, 'MacroPanelOff'), press(6, 'MacroPress')]
	await Promise.all(all)
	assert.deepEqual(sent.filter(([, v]) => v === '1/5').map(([f]) => f), ['MacroPress', 'MacroPanelOff', 'MacroPanelOff'])
	assert.equal(sent.findIndex(([, v]) => v === '1/6'), 1, 'another key does not wait')
})

test('no word of a label is broken on a key', () => {
	assert.equal(noBreak('CUT', '18'), '18')
	assert.equal(noBreak('CALL\nALL', '14'), '14')
	assert.equal(noBreak('ENCODER\n$(hongmix:encoder_load) %', 'auto'), 'auto')
	for (const w of ['INTERCOM\n$(hongmix:intercom_connected) IN', 'TALK\nDIRECTORS', 'CAPTIONS\nCLEAR']) assert.ok(Number(noBreak(w, '14')) < 14, w)
})

test('intercom keys show no $NA while HongMix has no numbers', () => {
	const values = variableValues({ inputs: [] }), defs = variableDefinitions({ inputs: [] })
	for (const n of [1, 2, 3, 4]) for (const k of ['name', 'status', 'volume']) assert.ok(defs[`intercom_${n}_${k}`] && values[`intercom_${n}_${k}`] !== undefined, `${n} ${k}`)
	assert.equal(values.intercom_1_status, 'OFFLINE')
})
