import { test } from 'node:test'
import assert from 'node:assert/strict'
import { actionDefinitions } from '../src/actions.js'
import { feedbackDefinitions } from '../src/feedbacks.js'
import { presetDefinitions } from '../src/presets.js'
import { generatedActions } from '../src/functions.js'
import { applyPatch } from '../src/patch.js'
import { delaySeconds, feedbackState, variableDefinitions, variableValues } from '../src/state.js'

const channel = (c, x = {}) => ({ channel: c, mode: 'delay', delay: 600, distance: 600.4, held: false, building: false, locked: false, onAir: false, camera: 2, max: 13800, warning: '', ...x })
const S = (a, b) => ({ inputs: [], replayDelay: [channel('A', a), channel('B', b)] })

/** The actions, what they sent and what they logged. `live` may change after the definitions were made. */
function actionsFor(first, live = first) {
	const sent = [], logs = []
	const defs = actionDefinitions(first, async (fn, p) => sent.push([fn, p]), null, (l, m) => logs.push(m), () => live)
	return { sent, logs, press: (id, options) => defs[id].callback({ options }) }
}

test('delay times: seconds, m:ss, h:mm:ss; anything else is refused', () => {
	assert.equal(delaySeconds('600'), 600)
	assert.equal(delaySeconds(' 10:00 '), 600)
	assert.equal(delaySeconds('90:00'), 5400)
	assert.equal(delaySeconds('1:30:05'), 5405)
	assert.equal(delaySeconds('0'), 0)
	for (const bad of ['', 'abc', '-5', '1:75', '1:75:00', '$NA', undefined]) assert.equal(delaySeconds(bad), null, String(bad))
})

test('one channel: Channel goes out under its own name; toggles stay HongMix\'s', async () => {
	const { sent, press } = actionsFor(S())
	await press('replay_delay_set', { channel: 'B', seconds: '30:00' })
	await press('replay_delay_nudge', { channel: 'A', seconds: -10 })
	await press('replay_delay_live', { channel: 'A' })
	await press('replay_delay_hold', { channel: 'A', hold: '' })
	await press('replay_delay_lock', { channel: 'B', lock: 'Toggle' })
	await press('replay_delay_mode', { channel: 'A', mode: 'On' })
	assert.deepEqual(sent, [
		['ReplayDelaySet', { Channel: 'B', value: '1800' }],
		['ReplayDelayNudge', { Channel: 'A', value: '-10' }],
		['ReplayDelayLive', { Channel: 'A' }],
		['ReplayDelayHold', { Channel: 'A' }],
		['ReplayDelayLock', { Channel: 'B', value: 'Toggle' }],
		['ReplayDelayMode', { Channel: 'A', value: 'On' }],
	])
})

test('only the Delay\'s sound: On, Off and Toggle go out as they are, without a channel', async () => {
	const { sent, press } = actionsFor(S())
	for (const on of ['On', 'Off', 'Toggle']) await press('replay_delay_sound_only', { on })
	assert.deepEqual(sent, ['On', 'Off', 'Toggle'].map((value) => ['ReplayDelaySoundOnly', { value }]))
})

test('an empty or broken variable never goes out as a delay', async () => {
	const { sent, logs, press } = actionsFor(S())
	await press('replay_delay_set', { channel: 'A', seconds: '' })
	await press('replay_delay_set', { channel: 'AB', seconds: 'soon' })
	await press('replay_delay_both', { seconds: '' })
	assert.deepEqual(sent, [])
	assert.equal(logs.length, 3)
})

test('both channels: toggles go one way, from the state at the press; only Delay channels are asked', async () => {
	const live = S({ held: true, locked: true }, { held: false, locked: true })
	const { sent, press } = actionsFor(S(), live)
	await press('replay_delay_hold', { channel: 'AB', hold: '' })
	await press('replay_delay_lock', { channel: 'AB', lock: 'Toggle' })
	assert.deepEqual(sent.splice(0), [
		['ReplayDelayHold', { Channel: 'A', value: 'On' }], ['ReplayDelayHold', { Channel: 'B', value: 'On' }],
		['ReplayDelayLock', { Channel: 'A', value: 'Off' }], ['ReplayDelayLock', { Channel: 'B', value: 'Off' }],
	])
	live.replayDelay[1].mode = 'replay'
	await press('replay_delay_live', { channel: 'AB' })
	assert.deepEqual(sent.splice(0), [['ReplayDelayLive', { Channel: 'A' }]])
	await press('replay_delay_mode', { channel: 'AB', mode: 'Toggle' })
	assert.deepEqual(sent, [['ReplayDelayMode', { Channel: 'A', value: 'On' }], ['ReplayDelayMode', { Channel: 'B', value: 'On' }]])
})

test('ReplayDelayBoth: HongMix answers OK with one channel locked, so the module says it', async () => {
	const { sent, logs, press } = actionsFor(S({}, { locked: true }))
	await press('replay_delay_both', { seconds: '10:00' })
	assert.deepEqual(sent, [['ReplayDelayBoth', { value: '600' }]])
	assert.deepEqual(logs, ['ReplayDelayBoth: Channel B is locked'])
})

test('ReplayDelayLive has no generated action (it would send the channel as Value and hit the selected one)', () => {
	const g = generatedActions([], () => {})
	assert.equal(g.api_ReplayDelayLive, undefined)
	assert.ok(g.api_VirtualPTZJoystickSpeed && g.api_VirtualPTZSmooth)
})

test('feedbacks: on air, building, running, held, locked, warning; A + B', () => {
	const f = (s, id, ch) => feedbackState(s, `replay_delay_${id}`, { channel: ch })
	const s = S({ onAir: true, held: true }, { building: true, warning: 'Not enough room' })
	assert.deepEqual(['on_air', 'held', 'building', 'running', 'locked', 'warning'].map((id) => f(s, id, 'A')), [true, true, false, false, false, false])
	assert.deepEqual(['on_air', 'held', 'building', 'running', 'locked', 'warning'].map((id) => f(s, id, 'B')), [false, false, true, false, false, true])
	assert.equal(f(s, 'on_air', 'AB'), true)
	assert.equal(f(s, 'held', 'AB'), false)
	assert.equal(f(S(), 'running', 'AB'), true)
	// on Replay (not Delay) the channel is not "a delay on air"
	assert.equal(f(S({ mode: 'replay', onAir: true }), 'on_air', 'A'), false)
	assert.equal(f({ replayDelay: [] }, 'held', 'AB'), false)
})

test('variables: status word, seconds, flags; a pushed patch moves them', () => {
	const s = S({ delay: 1800, distance: 1799.6, building: true, onAir: true })
	const v = variableValues(s)
	assert.equal(v.replay_a_status, 'BUILDING')
	assert.equal(v.replay_a_distance_seconds, 1799)
	assert.equal(v.replay_a_on_air, 'true')
	assert.equal(v.replay_a_max, '3:50:00')
	assert.equal(v.replay_b_status, 'DELAY')
	applyPatch(s, { 'replayDelay.0.building': false, 'replayDelay.0.held': true, 'replayDelay.1.delay': 0, 'replayDelay.1.distance': 0 })
	assert.equal(variableValues(s).replay_a_status, 'HOLD')
	assert.equal(variableValues(s).replay_b_status, 'LIVE')
	const defs = variableDefinitions(s)
	for (const k of Object.keys(v)) assert.ok(defs[k], `no definition: ${k}`)
})

test('every preset: its actions, feedbacks and their options exist (all pages)', () => {
	const state = { ...S(), inputs: [{ number: 1, name: 'Cam' }], multiLayouts: [{ input: 1, name: 'M', scene: 1, scenes: ['a'] }] }
	const actions = actionDefinitions(state, async () => {}, async () => {}, () => {})
	const feedbacks = feedbackDefinitions({ state })
	const { structure, presets } = presetDefinitions(state)
	const known = (def, options, where) => {
		assert.ok(def, where)
		const ids = def.options.map((o) => o.id)
		for (const k of Object.keys(options)) assert.ok(ids.includes(k), `${where}: no option "${k}"`)
	}
	for (const [id, p] of Object.entries(presets)) {
		for (const step of p.steps) for (const set of Object.values(step)) for (const a of set.actions ?? set) known(actions[a.actionId], a.options, `${id} › ${a.actionId}`)
		for (const f of p.feedbacks) known(feedbacks[f.feedbackId], f.options, `${id} › ${f.feedbackId}`)
	}
	for (const s of structure) for (const d of s.definitions) for (const id of typeof d === 'string' ? [d] : (d.presets ?? [d.presetId])) assert.ok(presets[id], `${s.id}: ${id}`)
})

test('LIVE presets act only after the key was held for a second', () => {
	const { presets } = presetDefinitions(S())
	for (const id of ['delay_a_live', 'delay_b_live', 'delay_ab_live']) {
		const [step] = presets[id].steps
		assert.deepEqual([step.down, step.up], [[], []])
		assert.equal(step[1000].options.runWhileHeld, true)
		assert.equal(step[1000].actions[0].actionId, 'replay_delay_live')
	}
})
