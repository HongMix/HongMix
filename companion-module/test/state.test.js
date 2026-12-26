import { test } from 'node:test'
import assert from 'node:assert/strict'
import { clock, feedbackState, percentUsed, shapeKey, variableValues } from '../src/state.js'

// a trimmed real answer of GET /companion.json
const S = {
	program: 3, preview: 1, ftb: false, recording: true, streaming: false,
	inputs: [
		{ number: 1, name: 'Colour', tally: 0, muted: false },
		{ number: 2, name: 'Presenter', tally: 1, muted: true },
		{ number: 3, name: 'PowerPoint', tally: 1, muted: false },
	],
	overlays: [{ channel: 1, input: 2, on: true }, { channel: 2, input: 0, on: false }],
	videoCue: { selected: 2, live: 1, liveName: 'Opener', nextName: 'Break', remaining: 65.4, length: 130.8, cues: ['Opener', 'Break'] },
	multiLayouts: [{ input: 4, name: 'Panel', scene: 2, sceneName: 'Duo', scenes: ['Solo', 'Duo'] }],
	talent: { running: true, remaining: -12.5, duration: 600, countUp: false, phase: 'overtime', timerText: '-0:12', message: 'Wrap up', messages: ['Wrap up', 'Louder'] },
	heldChanges: 1, changesDirectLive: false,
}

test('clock: minutes, overtime, unknown', () => {
	assert.equal(clock(65.4), '1:05')
	assert.equal(clock(-12.5), '-0:12')
	assert.equal(clock(-1, { unknownBelowZero: true }), '')
	assert.equal(clock(undefined), '')
})

test('variables: names come from the input list', () => {
	const v = variableValues(S)
	assert.equal(v.program_name, 'PowerPoint')
	assert.equal(v.preview_name, 'Colour')
	assert.equal(v.vc_next_name, 'Break')
	assert.equal(v.vc_remaining, '1:05')
	assert.equal(v.talent_time, '-0:12')
	assert.equal(v.ml4_scene_name, 'Duo')
	assert.equal(v.recording, 'true')
	assert.equal(v.input_2_name, 'Presenter')
	assert.equal(v.vc_progress, 50)
	assert.equal(v.talent_progress, 100) // overtime: full
})

test('percentUsed: unknown or nothing on air is 0, never outside 0–100', () => {
	assert.equal(percentUsed(-1, 100), 0) // HongMix: -1 = nothing on air
	assert.equal(percentUsed(30, 0), 0)
	assert.equal(percentUsed(25, 100), 75)
	assert.equal(percentUsed(150, 100), 0)
})

test('feedbacks: options arrive as strings from dropdowns', () => {
	assert.equal(feedbackState(S, 'program', { input: '3' }), true)
	assert.equal(feedbackState({ inputs: [{ number: 1, ptzTracking: true }, { number: 2 }] }, 'ptz_tracking', { input: '1' }), true)
	assert.equal(feedbackState({ inputs: [{ number: 1, ptzTracking: true }, { number: 2 }] }, 'ptz_tracking', { input: '2' }), false)
	assert.equal(feedbackState(S, 'program', { input: '1' }), false)
	assert.equal(feedbackState(S, 'tally', { input: '2' }), true)
	assert.equal(feedbackState(S, 'overlay', { channel: '1' }), true)
	assert.equal(feedbackState(S, 'overlay', { channel: '2' }), false)
	assert.equal(feedbackState(S, 'muted', { input: '2' }), true)
	assert.equal(feedbackState(S, 'vc_cue_live', { cue: '1' }), true)
	assert.equal(feedbackState(S, 'vc_cue_next', { cue: '2' }), true)
	assert.equal(feedbackState(S, 'ml_scene', { input: '4', scene: 2 }), true)
	assert.equal(feedbackState(S, 'talent_phase', { phase: 'overtime' }), true)
	assert.equal(feedbackState(S, 'talent_message', { message: '1' }), true)
	assert.equal(feedbackState(S, 'talent_message', { message: '2' }), false)
	assert.equal(feedbackState(S, 'changes_on_take'), true)
	assert.equal(feedbackState(S, 'changes_waiting'), true)
})

test('no connection: every feedback is off', () => {
	assert.equal(feedbackState(null, 'recording'), false)
	assert.deepEqual(variableValues(null), {})
})

test('shape changes only when lists change, not on every tick', () => {
	const k = shapeKey(S)
	assert.equal(shapeKey({ ...S, program: 1, talent: { ...S.talent, remaining: 3 } }), k)
	assert.notEqual(shapeKey({ ...S, videoCue: { ...S.videoCue, cues: ['Opener'] } }), k)
})

test('stream_disconnected: orange only when on and not connected', () => {
	assert.equal(feedbackState({ streaming: true, streamConnected: false }, 'stream_disconnected'), true)
	assert.equal(feedbackState({ streaming: true, streamConnected: true }, 'stream_disconnected'), false)
	assert.equal(feedbackState({ streaming: true }, 'stream_disconnected'), false) // older HongMix
	assert.equal(feedbackState({ streaming: false, streamConnected: false }, 'stream_disconnected'), false)
})

// Aux 1–3 (= Output 2–4): a key lights up when its aux carries that source
test('aux: lights for the input or source it carries', () => {
	const A = { ...S, aux: [{ aux: 1, output: 2, input: 3, source: 'Input' }, { aux: 2, output: 3, input: 0, source: 'Preview' }] }
	assert.equal(feedbackState(A, 'aux_source', { aux: 1, source: '3' }), true)
	assert.equal(feedbackState(A, 'aux_source', { aux: 1, source: '2' }), false)
	assert.equal(feedbackState(A, 'aux_source', { aux: 2, source: 'Preview' }), true)
	assert.equal(feedbackState(S, 'aux_source', { aux: 1, source: '3' }), false, 'older HongMix without aux: never lit')
})

// HongMix with two Video Cue players: player 1 stays in `videoCue` (older buttons), every player in `videoCuePlayers`
const P2 = { selected: 1, live: 2, liveName: 'Ad 2', nextName: 'Ad 1', remaining: 10, length: 20, cues: ['Ad 1', 'Ad 2'] }
const S2 = { ...S, videoCuePlayers: [{ player: 1, ...S.videoCue }, { player: 2, ...P2 }] }

test('Video Cue player 2: feedbacks follow its own cues', () => {
	assert.equal(feedbackState(S2, 'vc_cue_live', { cue: 2, player: 2 }), true)
	assert.equal(feedbackState(S2, 'vc_cue_live', { cue: 2 }), false, 'no player option: player 1, as before')
	assert.equal(feedbackState(S2, 'vc_cue_next', { cue: 1, player: 2 }), true)
	assert.equal(feedbackState({ ...S2, videoCuePlayers: [{ player: 2, ...P2, live: 0 }] }, 'vc_live', { player: 2 }), false)
	assert.equal(feedbackState(S, 'vc_live', { player: 2 }), false, 'a player that is not there never lights up')
})

test('Video Cue player 2: its own variables, player 1 keeps the old names', () => {
	const v = variableValues(S2)
	assert.equal(v.vc_live_name, 'Opener')
	assert.equal(v.vc2_live_name, 'Ad 2')
	assert.equal(v.vc2_next_number, 1)
	assert.equal(v.vc2_remaining, '0:10')
	assert.equal(v.vc2_progress, 50)
	assert.equal(v.vc2_cue_2_name, 'Ad 2')
	assert.equal(v.vc1_live_name, undefined, 'player 1 has no second set of names')
})

test('ME 2: feedbacks and variables follow /api/state, all off while ME 2 is off', () => {
	const on = {
		...S,
		inputs: S.inputs.map((i) => ({ ...i, me2Tally: i.number === 2 ? 1 : i.number === 1 ? 2 : 0 })),
		me2: { on: true, program: 2, preview: 1, follow: false, ftb: true, overlays: [{ channel: 1, input: 3, on: true }] },
		master: { ftb: false, overlays: [] },
	}
	assert.equal(feedbackState(on, 'me2_on'), true)
	assert.equal(feedbackState(on, 'me2_program', { input: '2' }), true)
	assert.equal(feedbackState(on, 'me2_preview', { input: '1' }), true)
	assert.equal(feedbackState(on, 'me2_program', { input: '3' }), false)
	assert.equal(feedbackState(on, 'me2_ftb'), true)
	assert.equal(feedbackState(on, 'master_ftb'), false)
	const v = variableValues(on)
	assert.equal(v.me2_on, 'true')
	assert.equal(v.me2_program, 2)
	assert.equal(v.me2_preview_name, 'Colour')
	const off = { ...S, me2: { on: false } }
	for (const id of ['me2_on', 'me2_ftb', 'master_ftb', 'me2_follow']) assert.equal(feedbackState(off, id), false)
	assert.equal(feedbackState(off, 'me2_program', { input: '2' }), false)
	assert.equal(variableValues(off).me2_program, 0)
	assert.equal(variableValues(S).me2_on, 'false') // HongMix before 2.9.6: no "me2" at all
})

test('data sources: stale feedback, freeze feedback and variables', () => {
	const D = {
		...S,
		dataSources: [
			{ number: 1, name: 'Players', rows: 12, row: 3, stale: false, failed: false, ageSeconds: 2, freezeOnAir: true, keepLast: true },
			{ number: 2, name: 'Scores', rows: 4, row: 1, stale: true, failed: true, ageSeconds: 95, freezeOnAir: false, keepLast: true },
		],
	}
	assert.equal(feedbackState(D, 'data_stale', {}), true)
	assert.equal(feedbackState(D, 'data_stale', { source: 'scores' }), true)
	assert.equal(feedbackState(D, 'data_stale', { source: 'Players' }), false)
	assert.equal(feedbackState(D, 'data_freeze', { source: 'Players' }), true)
	assert.equal(feedbackState(D, 'data_freeze', { source: 'Scores' }), false)
	assert.equal(feedbackState(S, 'data_stale', {}), false) // older HongMix: no dataSources
	const v = variableValues(D)
	assert.equal(v.data_stale, 'true')
	assert.equal(v.data_stale_count, 1)
	assert.equal(v.data_2_name, 'Scores')
	assert.equal(variableValues(S).data_stale, 'false')
	assert.notEqual(shapeKey(D), shapeKey(S))
})

test('Turn On Features feedbacks (3.0.1): on / locked by feature id', () => {
	const st = { features: [{ id: 'hyperdeck', on: true, locked: true }, { id: 'me2', on: true, locked: false }, { id: 'videohub', on: false, locked: false }] }
	assert.equal(feedbackState(st, 'feature_on', { feature: 'hyperdeck' }), true)
	assert.equal(feedbackState(st, 'feature_locked', { feature: 'HyperDeck' }), true)
	assert.equal(feedbackState(st, 'feature_locked', { feature: 'me2' }), false)
	assert.equal(feedbackState(st, 'feature_on', { feature: 'videohub' }), false)
	assert.equal(feedbackState({}, 'feature_on', { feature: 'hyperdeck' }), false) // older HongMix: no list
})

test('Replay Delay (3.0.2): variables and feedbacks per channel; older HongMix never on', () => {
	const s = {
		replayDelay: [
			{ channel: 'A', mode: 'delay', delay: 600, distance: 3725.5, held: true, building: false, locked: true, onAir: true, camera: 1, max: 13800 },
			{ channel: 'B', mode: 'replay', delay: 0, distance: 0, held: false, building: false, locked: false, onAir: false, camera: 3, max: 13800 },
		],
	}
	const v = variableValues(s)
	assert.equal(v.replay_a_mode, 'delay')
	assert.equal(v.replay_a_delay, '10:00')
	assert.equal(v.replay_a_distance, '1:02:05')
	assert.equal(v.replay_b_mode, 'replay')
	assert.equal(v.replay_b_delay, '')
	assert.equal(feedbackState(s, 'replay_delay_on', { channel: 'A' }), true)
	assert.equal(feedbackState(s, 'replay_delay_on', { channel: 'B' }), false)
	assert.equal(feedbackState(s, 'replay_delay_held', { channel: 'A' }), true)
	assert.equal(feedbackState(s, 'replay_delay_locked', { channel: 'A' }), true)
	assert.equal(feedbackState(s, 'replay_delay_live', { channel: 'A' }), false)
	const live = { replayDelay: [{ channel: 'A', mode: 'delay', delay: 0, distance: 0, held: false }] }
	assert.equal(feedbackState(live, 'replay_delay_live', { channel: 'A' }), true)
	assert.equal(feedbackState(S, 'replay_delay_on', { channel: 'A' }), false)
	assert.equal(variableValues(S).replay_a_mode, undefined)
})

test('feedbacks: an input typed as a name lights like its number', () => {
	for (const input of ['PowerPoint', ' powerpoint ', '3', 3]) assert.equal(feedbackState(S, 'program', { input }), true, `${input}`)
	assert.equal(feedbackState(S, 'preview', { input: 'Colour' }), true)
	assert.equal(feedbackState(S, 'tally', { input: 'presenter' }), true)
	assert.equal(feedbackState(S, 'muted', { input: 'Presenter' }), true)
	assert.equal(feedbackState(S, 'program', { input: 'Nobody' }), false)
	assert.equal(feedbackState({ ...S, aux: [{ aux: 1, input: 2, source: 'Input' }] }, 'aux_source', { aux: 1, source: 'Presenter' }), true)
	// a name that names nothing is not "the selected Virtual PTZ"
	const vs = { ...S, virtualPTZ: [{ input: 2, selected: true, following: true }] }
	assert.equal(feedbackState(vs, 'vptz_following', { input: '' }), true)
	assert.equal(feedbackState(vs, 'vptz_following', { input: 'Presenter' }), true)
	assert.equal(feedbackState(vs, 'vptz_following', { input: 'Nobody' }), false)
})
