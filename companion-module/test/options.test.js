import { test } from 'node:test'
import assert from 'node:assert/strict'
import { presetDefinitions } from '../src/presets.js'
import { actionDefinitions } from '../src/actions.js'
import { feedbackDefinitions } from '../src/feedbacks.js'
import { fillLeftOut } from '../src/upgrades.js'

const state = {
	inputs: [{ number: 1, name: 'Cam 1' }, { number: 2, name: 'Cam 2' }],
	videoCuePlayers: [{ player: 1, cues: ['a'], selected: 1 }, { player: 2, cues: ['b'], selected: 1 }],
	virtualPTZ: [{ input: 2, name: 'Wide', zoom: 1 }],
}

// Companion 5 silently skips an action whose option is missing or not allowed: the button would be dead
test('every ready-made button gives each option an allowed value', () => {
	const { presets } = presetDefinitions(state)
	const actions = actionDefinitions(state, async () => {}, null, () => {}), feedbacks = feedbackDefinitions({ state })
	const bad = []
	const check = (preset, id, def, options) => {
		for (const o of def?.options ?? []) {
			if (o.type === 'static-text') continue
			const v = options?.[o.id], at = `${preset}: ${id}.${o.id} = ${JSON.stringify(v)}`
			if (v === undefined) bad.push(at)
			else if (typeof v === 'object') continue // an expression
			else if (o.type === 'dropdown' && !o.allowCustom && !o.choices.some((c) => c.id === v)) bad.push(at)
			else if (o.type === 'number' && (typeof v !== 'number' || v < o.min || v > o.max)) bad.push(at)
		}
	}
	for (const [id, p] of Object.entries(presets)) {
		for (const step of p.steps ?? [])
			for (const set of Object.values(step)) for (const a of set?.actions ?? (Array.isArray(set) ? set : [])) check(id, a.actionId, actions[a.actionId], a.options)
		for (const f of p.feedbacks ?? []) check(id, f.feedbackId, feedbacks[f.feedbackId], f.options)
	}
	assert.deepEqual(bad, [])
})

test('buttons placed from an older module get the options they lacked; chosen ones stay', () => {
	const val = (value) => ({ isExpression: false, value })
	const r = fillLeftOut({}, {
		actions: [
			{ actionId: 'vc_go', options: {} }, { actionId: 'vc_go', options: { player: val(3) } },
			{ actionId: 'ptz_track', options: { input: val('1'), mode: val('Start'), shot: val('Waist') } }, { actionId: 'cut', options: {} },
		],
		feedbacks: [{ feedbackId: 'vc_live', options: {} }, { feedbackId: 'program', options: { input: val('1') } }],
	})
	assert.equal(r.updatedConfig, null)
	assert.deepEqual(r.updatedActions, [
		{ actionId: 'vc_go', options: { player: val(1) } },
		{ actionId: 'ptz_track', options: { input: val('1'), mode: val('Start'), shot: val('Waist'), zoom: val('') } },
	])
	assert.deepEqual(r.updatedFeedbacks, [{ feedbackId: 'vc_live', options: { player: val(1) } }])
})
