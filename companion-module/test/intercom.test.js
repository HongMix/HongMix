// Phone intercom and recording pause (HongMix 3.0.7+)
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { actionDefinitions } from '../src/actions.js'
import { feedbackDefinitions } from '../src/feedbacks.js'
import { presetDefinitions } from '../src/presets.js'
import { feedbackState, shapeKey, variableDefinitions, variableValues } from '../src/state.js'
import { TalkHold } from '../src/intercom-hold.js'

const seat = (number, x = {}) => ({ number, name: `P${number}`, role: `Camera ${number}`, tally: 'off', connected: true, speaking: false, calling: false, muted: false, ping: 30, talk: false, listen: true, volume: 75, ...x })
const S = {
	inputs: [{ number: 1, name: 'Cam 1' }],
	intercom: { on: true, connected: 3, talkAll: false, talkDirectors: true, talkingTo: 'directors, 1', calls: 1, calling: 2, callingName: 'P2', micMuted: false, soundMuted: true, picture: false,
		seats: [seat(1, { talk: true, tally: 'program' }), seat(2, { calling: true, muted: true, listen: false }), seat(3, { connected: false, ping: -1 }), seat(0, { role: 'Director' })] },
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms))

test('every intercom and pause preset uses actions, feedbacks and variables that exist', () => {
	const actions = actionDefinitions(S, async () => {}, async () => {}, () => {})
	const feedbacks = feedbackDefinitions({ state: S })
	const vars = variableDefinitions(S)
	const { structure, presets } = presetDefinitions(S)
	let count = 0
	for (const page of ['intercom', 'rec_pause']) {
		for (const g of structure.find((s) => s.id === page).definitions) {
			for (const id of g.presetId ? [g.presetId] : g.presets) {
				count++
				const p = presets[id]
				assert.ok(p, id)
				for (const a of [...p.steps[0].down, ...p.steps[0].up]) {
					const def = actions[a.actionId]
					assert.ok(def, `${id}: action ${a.actionId}`)
					for (const o of Object.keys(a.options)) assert.ok(def.options.some((x) => x.id === o), `${id}: option ${o}`)
				}
				for (const f of p.feedbacks) assert.ok(feedbacks[f.feedbackId], `${id}: feedback ${f.feedbackId}`)
				const text = p.style.text.replaceAll('$(local:number)', '1')
				for (const [, v] of text.matchAll(/\$\(hongmix:([^)]+)\)/g)) assert.ok(vars[v], `${id}: variable ${v}`)
			}
		}
	}
	assert.ok(count > 20)
})

test('numbers, not names: a renamed person keeps the button', () => {
	const renamed = structuredClone(S)
	renamed.intercom.seats[0].name = 'Someone else'
	assert.equal(shapeKey(renamed), shapeKey(S))
	assert.equal(feedbackState(renamed, 'intercom_talking', { number: '1' }), true)
})

test('feedbacks: talking, calling (blinks), not connected, muted', () => {
	const f = (id, number, x = {}, now = 0) => feedbackState(S, id, { number, ...x }, now)
	assert.equal(f('intercom_talking', '1'), true)
	assert.equal(f('intercom_talking', 'all'), false)
	assert.equal(f('intercom_talking', 'directors'), true)
	assert.deepEqual([0, 499, 500, 999, 1000].map((t) => f('intercom_call_from', '2', { blink: true }, t)), [true, true, false, false, true])
	assert.equal(f('intercom_call_from', '2', { blink: false }, 500), true)
	assert.equal(f('intercom_call_from', '1'), false)
	assert.equal(f('intercom_offline', '3'), true)
	assert.equal(f('intercom_offline', '1'), false)
	assert.equal(f('intercom_muted', '2'), true)
	assert.equal(f('intercom_not_heard', '2'), true)
	assert.equal(feedbackState(S, 'intercom_sound_muted'), true)
	assert.equal(feedbackState(S, 'intercom_picture_off'), true)
	assert.equal(feedbackState({ inputs: [] }, 'intercom_calling'), false, 'older HongMix')
})

test('variables: status word, ping, who I talk to', () => {
	const v = variableValues(S)
	assert.deepEqual([1, 2, 3].map((n) => v[`intercom_${n}_status`]), ['TALK', 'CALLING', 'OFFLINE'])
	assert.equal(v.intercom_1_ping, 30)
	assert.equal(v.intercom_3_ping, '')
	assert.equal(v.intercom_talking_to, 'directors, 1')
	assert.equal(v.intercom_0_name, undefined)
	for (const k of Object.keys(v)) if (k.startsWith('intercom')) assert.ok(variableDefinitions(S)[k], k)
})

test('recording pause: state, words and functions', async () => {
	assert.equal(variableValues({ ...S, recordingPaused: true, recordingPausedCount: 1, recordingPausedSeconds: 65 }).recording_paused, 'PAUSED 1:05')
	assert.equal(variableValues({ ...S, recordingPaused: false, recordingPausedCount: 2 }).recording_paused, '2 PAUSED')
	assert.equal(variableValues(S).recording_paused, '')
	assert.equal(feedbackState({ recordingPaused: true, recordingPausedCount: 1 }, 'recording_paused'), true)
	assert.equal(feedbackState({ recordingPaused: false, recordingPausedCount: 1 }, 'recording_part_paused'), true)
	const sent = []
	const a = actionDefinitions(S, async (fn, p) => sent.push([fn, p?.input]), null, () => {})
	await a.recording_pause.callback({ options: { mode: 'PauseResume' } })
	await a.multicorder_pause.callback({ options: { mode: 'Pause', input: 2 } })
	assert.deepEqual(sent, [['PauseResumeRecording', undefined], ['PauseMultiCorder', 2]])
})

test('listen and volume are sent as HongMix reads them', async () => {
	const sent = []
	const a = actionDefinitions(S, async (fn, p) => sent.push(`${fn} ${p.value}`), null, () => {})
	await a.intercom_listen.callback({ options: { number: 2, mode: 'toggle' } })
	await a.intercom_volume_step.callback({ options: { number: 2, step: 5 } })
	await a.intercom_volume_step.callback({ options: { number: 2, step: -5 } })
	assert.deepEqual(sent, ['IntercomListen 2;toggle', 'IntercomVolume 2;+5', 'IntercomVolume 2;-5'])
})

test('hold: renewed while down, one release, nothing after it', async () => {
	const sent = []
	const h = new TalkHold(async (fn, v) => (sent.push(`${fn} ${v}`), true), { every: 20 })
	h.press(1)
	h.press(1)
	await wait(70)
	const holds = sent.length
	assert.ok(holds >= 2 && sent.every((s) => s === 'IntercomTalkHold 1'))
	await h.release(1)
	await wait(50)
	assert.equal(sent.filter((s) => s === 'IntercomTalkOff 1').length, 1)
	assert.equal(sent.at(-1), 'IntercomTalkOff 1')
})

test('hold: a renewal still on its way at the release is closed again', async () => {
	const sent = []
	let let_go
	const h = new TalkHold((fn) => { sent.push(fn); return fn === 'IntercomTalkHold' ? new Promise((r) => (let_go = r)) : Promise.resolve(true) }, { every: 1000 })
	h.press('all')
	const done = h.release('all')
	let_go(true)
	await done
	assert.deepEqual(sent, ['IntercomTalkHold', 'IntercomTalkOff', 'IntercomTalkOff'])
})

test('hold: goes on through a lost network, stops when refused, when stopped and when the release never comes', async () => {
	let answer = null, sent = []
	const h = new TalkHold(async (fn) => (sent.push(fn), answer), { every: 15, longest: 80 })
	h.press(1)
	await wait(40)
	assert.ok(sent.length >= 2, 'not reached: tried again')
	answer = false
	await wait(40)
	assert.equal(h.held.size, 0, 'refused: no more')
	answer = true
	h.press(2)
	h.stop()
	sent = []
	await wait(40)
	assert.deepEqual(sent, [], 'stopped: silent')
	h.press(3)
	await wait(150)
	assert.equal(h.held.size, 0)
	assert.equal(sent.at(-1), 'IntercomTalkOff', 'a key stuck down is released')
})
