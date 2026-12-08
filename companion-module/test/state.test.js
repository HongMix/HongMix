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
