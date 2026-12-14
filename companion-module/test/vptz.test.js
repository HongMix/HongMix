import { test } from 'node:test'
import assert from 'node:assert/strict'
import { presetDefinitions } from '../src/presets.js'
import { actionDefinitions, vptzMove } from '../src/actions.js'
import { feedbackDefinitions } from '../src/feedbacks.js'
import { feedbackState, shapeKey, variableDefinitions, variableValues, vptzOf } from '../src/state.js'

// /companion.json › virtualPTZ as HongMix 3.0.0 sends it
const state = {
	inputs: [{ number: 1, name: 'Cam 4K' }, { number: 2, name: 'Host' }, { number: 3, name: 'Guest' }],
	program: 2,
	virtualPTZ: [
		{ input: 2, name: 'Host', source: 1, zoom: 2.04, mode: 'auto', face: 'B', following: true, personSeen: true, onAir: true, selected: false, preset: 0, cameraMode: 'cut' },
		{ input: 3, name: 'Guest', source: 1, zoom: 1.5, mode: 'manual', face: '', following: false, personSeen: false, onAir: false, selected: true, preset: 2, cameraMode: 'glide' },
	],
}

test('Virtual PTZ: variables per input and for the selected one', () => {
	const defs = variableDefinitions(state)
	for (const k of ['vptz_selected', 'vptz_selected_name', 'vptz_2_zoom', 'vptz_2_mode', 'vptz_2_face', 'vptz_3_status']) assert.ok(defs[k], k)
	const v = variableValues(state)
	assert.equal(v.vptz_selected, 3)
	assert.equal(v.vptz_selected_name, 'Guest')
	assert.equal(v.vptz_2_zoom, '2.0')
	assert.equal(v.vptz_2_mode, 'auto')
	assert.equal(v.vptz_2_face, 'B')
	assert.equal(v.vptz_2_status, 'AUTO B')
	assert.equal(v.vptz_3_status, '1.5x')
	// older HongMix (no virtualPTZ): nothing breaks
	assert.equal(variableValues({ inputs: [] }).vptz_selected, 0)
})

test('Virtual PTZ: feedbacks (following, person, on air, selected; empty input = selected)', () => {
	assert.equal(feedbackState(state, 'vptz_following', { input: '2' }), true)
	assert.equal(feedbackState(state, 'vptz_following', { input: '' }), false)
	assert.equal(feedbackState(state, 'vptz_face', { input: '2', face: 'B' }), true)
	assert.equal(feedbackState(state, 'vptz_face', { input: '2', face: 'A' }), false)
	assert.equal(feedbackState(state, 'vptz_on_air', { input: '2' }), true)
	assert.equal(feedbackState(state, 'vptz_on_air', { input: '3' }), false)
	assert.equal(feedbackState(state, 'vptz_selected', { input: '' }), true)
	assert.equal(vptzOf(state, '').input, 3)
	assert.equal(feedbackState({ inputs: [] }, 'vptz_following', { input: '' }), false)
	assert.notEqual(shapeKey(state), shapeKey({ ...state, virtualPTZ: [] }))
})

test('Virtual PTZ: actions send the right functions', async () => {
	const sent = []
	const a = actionDefinitions(state, async (fn, p) => sent.push([fn, p]), null, () => {})
	await a.vptz_move.callback({ options: { input: '', dir: 'left', step: 0.2 } })
	await a.vptz_move.callback({ options: { input: '3', dir: 'in', step: 0.1 } })
	await a.vptz_preset.callback({ options: { input: '2', mode: 'Save', preset: 4 } })
	await a.vptz_follow.callback({ options: { input: '', mode: 'OnOff' } })
	await a.vptz_follow_face.callback({ options: { input: '2', face: 'C' } })
	await a.vptz_speed.callback({ options: { input: '', speed: 0.8 } })
	await a.vptz_select.callback({ options: { input: '3' } })
	assert.deepEqual(sent, [
		['VirtualPTZPan', { value: '-0.2' }],
		['VirtualPTZZoom', { input: '3', value: '0.1' }],
		['VirtualPTZSavePreset', { input: '2', value: '4' }],
		['VirtualPTZFollowOnOff', {}],
		['VirtualPTZFollowFace', { input: '2', value: 'C' }],
		['VirtualPTZSpeed', { value: '0.8' }],
		['VirtualPTZSelect', { input: '3' }],
	])
	assert.deepEqual(vptzMove('down'), ['VirtualPTZTilt', 1])
	assert.deepEqual(vptzMove('out'), ['VirtualPTZZoom', -1])
})

test('Virtual PTZ preset page: every action and feedback exists, one template value per input', () => {
	const { structure, presets } = presetDefinitions(state)
	const page = structure.find((s) => s.id === 'virtualptz')
	assert.ok(page)
	const actions = actionDefinitions(state, async () => {}, null, () => {})
	const feedbacks = feedbackDefinitions({ state })
	const ids = page.definitions.flatMap((d) => (d.type === 'template' ? [d.presetId] : d.presets))
	assert.equal(page.definitions.find((d) => d.id === 'vptz_take_t').templateValues.length, 2)
	for (const id of ids) {
		const p = presets[id]
		assert.ok(p, id)
		for (const a of p.steps[0].down) assert.ok(actions[a.actionId], `${id}: action ${a.actionId}`)
		for (const f of p.feedbacks) assert.ok(feedbacks[f.feedbackId], `${id}: feedback ${f.feedbackId}`)
	}
	// no Virtual PTZ yet: the page is there (templates empty), nothing throws
	const empty = presetDefinitions({ inputs: [] })
	assert.ok(empty.structure.find((s) => s.id === 'virtualptz'))
})
