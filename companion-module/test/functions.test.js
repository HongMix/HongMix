import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import {
	FUNCTIONS, actionId, argOption, callParams, compare, expandName, generatable, generatedActions,
	inputStateFields, onlyMeters, stateVariables, stateVariablesKey, valueAt, CONFIRM_ID,
} from '../src/functions.js'
import { actionDefinitions } from '../src/actions.js'
import { trim } from '../scripts/gen-functions.mjs'

const docs = fileURLToPath(new URL('../../docs/api/functions.json', import.meta.url))

test('functions-data.js is in step with docs/api/functions.json (run npm run gen)', { skip: !existsSync(docs) }, () => {
	assert.deepEqual(FUNCTIONS, trim(JSON.parse(readFileSync(docs, 'utf8'))))
})

test('expandName: braces, number and letter ranges', () => {
	assert.deepEqual(expandName('Cut'), ['Cut'])
	assert.deepEqual(expandName('Transition1–4'), ['Transition1', 'Transition2', 'Transition3', 'Transition4'])
	assert.deepEqual(expandName('OverlayInput1–8In').slice(0, 2), ['OverlayInput1In', 'OverlayInput2In'])
	assert.equal(expandName('Bus[A–G]SoloOn').length, 7)
	assert.equal(expandName('Bus[A–G]SoloOn')[6], 'BusGSoloOn')
	assert.deepEqual(expandName('SetCCGain{R,G,B,RGB}'), ['SetCCGainR', 'SetCCGainG', 'SetCCGainB', 'SetCCGainRGB'])
	assert.equal(expandName('{Fade,Merge,Wipe,Slide,Fly,CrossZoom,Zoom}').length, 7)
	assert.equal(actionId('SetCCGain{R,G,B,RGB}'), 'api_SetCCGain_R_G_B_RGB')
})

test('generated actions: unique ids, local-only and test helpers left out, no clash with hand-made ids', () => {
	const g = generatable()
	assert.ok(g.length > 300, `only ${g.length}`)
	assert.ok(!g.some((f) => f.scope !== 'all'))
	assert.ok(!g.some((f) => /^Test/.test(f.name)))
	const ids = g.map((f) => actionId(f.name))
	assert.equal(new Set(ids).size, ids.length, 'ids are unique')
	const made = Object.keys(actionDefinitions(null, () => {}))
	assert.ok(!made.some((id) => id.startsWith('api_')))
	const all = actionDefinitions(null, () => {}, () => {})
	assert.ok(all.cut && all.api_Cut && all.api_RemoveInput)
})

test('generated actions: call params, variants, dangerous needs the box', async () => {
	const sent = []
	const logs = []
	const defs = generatedActions([{ id: '1', label: '1. Cam' }], (fn, q) => sent.push([fn, q]), (l, m) => logs.push(m))
	await defs.api_Transition1_4.callback({ options: { variant: 'Transition3', input: '2' } })
	assert.deepEqual(sent.pop(), ['Transition3', { Input: '2' }])
	await defs.api_SetVolume.callback({ options: { input: '1', value: 40 } })
	assert.deepEqual(sent.pop(), ['SetVolume', { Input: '1', Value: '40' }])
	await defs.api_RemoveInput.callback({ options: { input: '1' } })
	assert.equal(sent.length, 0, 'not sent without the box')
	assert.match(logs.pop(), /dangerous/)
	await defs.api_RemoveInput.callback({ options: { input: '1', [CONFIRM_ID]: true } })
	assert.deepEqual(sent.pop(), ['RemoveInput', { Input: '1' }])
	assert.match(defs.api_RemoveInput.name, /⚠/)
	// optional number stays empty
	await defs.api_VideoCueGo.callback({ options: { player: '' } })
	assert.deepEqual(sent.pop(), ['VideoCueGo', {}])
})

test('argOption: types become the right Companion fields', () => {
	assert.equal(argOption({ name: 'Value', type: 'number', optional: false, min: 0, max: 100 }).type, 'number')
	assert.equal(argOption({ name: 'Value', type: 'number', optional: true }).type, 'textinput')
	const e = argOption({ name: 'Value', type: 'enum', optional: false, values: ['Fade', 'Merge'] })
	assert.deepEqual(e.choices.map((c) => c.id), ['Fade', 'Merge'])
	assert.equal(argOption({ name: 'Input', type: 'input', optional: true }, [{ id: '1', label: '1' }]).choices[0].id, '')
	assert.equal(callParams({ safe: true, args: [{ name: 'Input' }] }, { input: '' }).Input, undefined)
})

test('state feedback helpers', () => {
	const s = { outputs: [{ running: true }], inputs: [{ number: 1, meterL: -12.5 }], recording: false }
	assert.equal(valueAt(s, 'outputs.0.running'), true)
	assert.equal(valueAt(s, 'outputs.5.running'), undefined)
	assert.equal(compare(true, 'eq', 'true'), true)
	assert.equal(compare(false, 'eq', 'TRUE'), false)
	assert.equal(compare(-12.5, 'gt', '-20'), true)
	assert.equal(compare('x', 'gt', '1'), false)
	assert.equal(compare(undefined, 'ne', 'x'), false, 'a path that is not there never lights up')
	assert.equal(compare(0, 'truthy'), false)
	assert.ok(inputStateFields().includes('muted'))
	assert.ok(onlyMeters(['inputs.2.meterL', 'masterMeterR']))
	assert.ok(!onlyMeters(['inputs.2.meterL', 'program']))
	assert.ok(!onlyMeters([]))
})

test('state variables: top-level values and list fields, ids safe for Companion', () => {
	const s = {
		program: 3, apiVersion: '1', recording: true, inputs: [{ number: 2, name: 'Cam', key: 'u', volume: 80, muted: false }],
		outputs: [{ name: 'Rec', running: true, error: '' }], buses: [{ bus: 'Master', volume: 100 }, { bus: 'A', muted: true }],
		videoCue: { cues: [] },
	}
	const { defs, values } = stateVariables(s)
	assert.equal(values.state_program, 3)
	assert.equal(values.state_recording, 'true')
	assert.equal(values.input_2_volume, 80)
	assert.equal(values.input_2_muted, 'false')
	assert.equal(values.input_2_name, undefined, 'names come from state.js')
	assert.equal(values.output_1_running, 'true')
	assert.equal(values.bus_A_muted, 'true')
	assert.ok(Object.keys(defs).every((id) => /^[A-Za-z0-9_-]+$/.test(id)))
	assert.equal(stateVariablesKey(defs), stateVariablesKey(stateVariables({ ...s, program: 1 }).defs), 'values alone do not redefine')
	assert.deepEqual(stateVariables(null), { defs: {}, values: {} })
})

test('generated actions: no choice that HongMix always refuses; old buttons still send what they sent', async () => {
	const sent = []
	const defs = generatedActions([{ id: '1', label: '1. Cam' }], (fn, q) => sent.push([fn, q]))
	const press = async (id, options) => {
		await defs[id].callback({ options })
		return sent.pop()
	}
	const field = (id, name) => defs[id].options.find((o) => o.id === name)
	const page = field('api_SetTablePage', 'value')
	assert.deepEqual([page.choices.map((c) => c.id), page.default, page.allowCustom], [['Next', 'Previous'], 'Next', true])
	assert.deepEqual(await press('api_SetTablePage', { input: '2', selectedname: '', value: '3' }), ['SetTablePage', { Input: '2', Value: '3' }])
	const video = field('api_GuestCallReturnVideo', 'value')
	assert.deepEqual([video.choices.map((c) => c.id), video.default, video.allowCustom], [['program', 'preview', '1'], 'program', true])
	const add = field('api_AddInput', 'value')
	assert.deepEqual([add.type, add.default, add.choices], ['textinput', '', undefined])
	assert.deepEqual(await press('api_AddInput', { value: 'NDI|Cam' }), ['AddInput', { Value: 'NDI|Cam' }])
	for (const fn of ['PluginOff', 'PluginOnOff']) {
		assert.deepEqual(defs[`api_${fn}`].options.map((o) => [o.id, o.default]), [['input', ''], ['value', '']])
		assert.deepEqual(await press(`api_${fn}`, { input: '2', value: 'eq' }), [fn, { Input: '2', Value: 'eq' }])
		assert.deepEqual(await press(`api_${fn}`, { value: 'A,comp' }), [fn, { Value: 'A,comp' }], 'made before the Input field')
	}
})
