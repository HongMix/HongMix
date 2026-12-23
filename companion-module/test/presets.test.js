import { test } from 'node:test'
import assert from 'node:assert/strict'
import { presetDefinitions } from '../src/presets.js'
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
	assert.deepEqual(sent, [['MacroPanelOn', { value: '2/7' }], ['MacroPanelOff', { value: '2/7' }]])
})
