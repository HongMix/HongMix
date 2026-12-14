import { test } from 'node:test'
import assert from 'node:assert/strict'
import { feedbackState, shapeKey, variableDefinitions, variableValues } from '../src/state.js'
import { actionDefinitions } from '../src/actions.js'
import { feedbackDefinitions } from '../src/feedbacks.js'
import { presetDefinitions } from '../src/presets.js'

const S = {
	program: 3,
	preview: 4,
	inputs: [
		{ number: 3, name: 'Cam A' },
		{ number: 4, name: 'Cam B' },
	],
	ccu: {
		panelActive: true,
		coarse: false,
		selected: 1,
		selectedInput: 3,
		cameras: [
			{
				cam: 1,
				input: 3,
				name: 'Cam A',
				protocol: 'blackmagic',
				type: 'BMD REST',
				ip: '10.0.0.11',
				experimental: false,
				controlled: true,
				tally: 'program',
				autoIris: true,
				calling: false,
				selected: true,
				values: {
					iris: 'F2.8',
					gain: '+6 dB',
					shutter: '1/50',
					nd: 'ND 2',
					wb: '5600K',
					tint: '0',
					masterblack: '+3',
					saturation: '100',
					detail: 'ON',
					knee: 'OFF',
					bars: 'OFF',
					autoiris: 'ON',
				},
				numbers: { iris: 2.8, gain: 6, masterblack: 3 },
				supported: [
					'autoiris',
					'bars',
					'iris',
					'gain',
					'shutter',
					'nd',
					'wb',
					'tint',
					'masterblack',
					'saturation',
					'detail',
					'knee',
				],
				awb: true,
				abb: false,
				af: true,
			},
			{
				cam: 2,
				input: 4,
				name: 'Cam B',
				protocol: 'visca',
				type: 'VISCA',
				ip: '10.0.0.12',
				experimental: false,
				controlled: true,
				tally: 'preview',
				autoIris: false,
				calling: true,
				selected: false,
				values: { iris: 'F4', bars: 'ON', detail: 'OFF', knee: 'ON' },
				numbers: { iris: 4, gain: 0 },
				supported: ['iris', 'bars'],
			},
		],
	},
}

test('feedbacks: tally, selected, switches, calling', () => {
	assert.equal(feedbackState(S, 'ccu_tally_program', { camera: '3' }), true)
	assert.equal(feedbackState(S, 'ccu_tally_program', { camera: '4' }), false)
	assert.equal(feedbackState(S, 'ccu_tally_preview', { camera: '4' }), true)
	assert.equal(feedbackState(S, 'ccu_tally_program', { camera: '' }), true) // selected camera
	assert.equal(feedbackState(S, 'ccu_selected', { camera: '3' }), true)
	assert.equal(feedbackState(S, 'ccu_selected', { camera: '4' }), false)
	assert.equal(feedbackState(S, 'ccu_auto_iris', { camera: '' }), true)
	assert.equal(feedbackState(S, 'ccu_auto_iris', { camera: '4' }), false)
	assert.equal(feedbackState(S, 'ccu_detail', { camera: '3' }), true)
	assert.equal(feedbackState(S, 'ccu_knee', { camera: '3' }), false)
	assert.equal(feedbackState(S, 'ccu_knee', { camera: '4' }), true)
	assert.equal(feedbackState(S, 'ccu_bars', { camera: '4' }), true)
	assert.equal(feedbackState(S, 'ccu_calling', { camera: '4' }), true)
	assert.equal(feedbackState(S, 'ccu_calling', { camera: '' }), false)
	assert.equal(feedbackState(S, 'ccu_panel_active'), true)
	assert.equal(feedbackState(S, 'ccu_coarse'), false)
	assert.equal(feedbackState({ ...S, ccu: { ...S.ccu, coarse: true, panelActive: false } }, 'ccu_coarse'), true)
	assert.equal(feedbackState({}, 'ccu_tally_program', { camera: '' }), false) // old HongMix: no ccu
	assert.equal(feedbackState({ ...S, ccu: { cameras: [] } }, 'ccu_selected', { camera: '' }), false)
})

test('feedbacks: supported / unsupported / value compare', () => {
	assert.equal(feedbackState(S, 'ccu_supported', { control: 'gain', camera: '' }), true)
	assert.equal(feedbackState(S, 'ccu_supported', { control: 'gain', camera: '4' }), false)
	assert.equal(feedbackState(S, 'ccu_unsupported', { control: 'gain', camera: '4' }), true)
	assert.equal(feedbackState(S, 'ccu_unsupported', { control: 'gain', camera: '' }), false)
	assert.equal(feedbackState({ ...S, ccu: { cameras: [] } }, 'ccu_unsupported', { control: 'gain', camera: '' }), false)
	assert.equal(feedbackState(S, 'ccu_value', { control: 'iris', op: 'eq', value: '2.8', camera: '' }), true)
	assert.equal(feedbackState(S, 'ccu_value', { control: 'iris', op: 'gt', value: '2', camera: '3' }), true)
	assert.equal(feedbackState(S, 'ccu_value', { control: 'iris', op: 'lt', value: '2', camera: '3' }), false)
	assert.equal(feedbackState(S, 'ccu_value', { control: 'gain', op: 'lt', value: '1', camera: '4' }), true)
	assert.equal(feedbackState(S, 'ccu_value', { control: 'tint', op: 'eq', value: '0', camera: '' }), false) // no number
	assert.equal(feedbackState(S, 'ccu_value', { control: 'iris', op: 'eq', value: 'x', camera: '' }), false)
})

test('variables: selected camera and per CAM key', () => {
	const v = variableValues(S)
	assert.equal(v.ccu_cam, 1)
	assert.equal(v.ccu_name, 'Cam A')
	assert.equal(v.ccu_ip, '10.0.0.11')
	assert.equal(v.ccu_type, 'BMD REST')
	assert.equal(v.ccu_iris, 'F2.8')
	assert.equal(v.ccu_gain, '+6 dB')
	assert.equal(v.ccu_master_black, '+3')
	assert.equal(v.ccu_sat, '100')
	assert.equal(v.ccu_contrast, '') // missing → ''
	assert.equal(v.ccu_panel, 'ACTIVE')
	assert.equal(v.ccu2_name, 'Cam B')
	assert.equal(v.ccu2_iris, 'F4')
	assert.equal(v.ccu2_gain, '')
	assert.equal(v.ccu1_shutter, '1/50')
	assert.equal(variableValues({ ...S, ccu: { ...S.ccu, panelActive: false } }).ccu_panel, 'LOCKED')
	const none = variableValues({ inputs: [] })
	assert.equal(none.ccu_cam, 0)
	assert.equal(none.ccu_iris, '')
	const d = variableDefinitions(S)
	for (const id of Object.keys(v).filter((k) => k.startsWith('ccu'))) assert.ok(d[id], `definition ${id}`)
})

test('shapeKey changes with the CCU cameras', () => {
	const other = { ...S, ccu: { ...S.ccu, cameras: [{ ...S.ccu.cameras[0], name: 'Studio' }, S.ccu.cameras[1]] } }
	assert.notEqual(shapeKey(S), shapeKey(other))
	assert.equal(shapeKey(S), shapeKey({ ...S, ccu: { ...S.ccu, panelActive: false } }))
})

test('every CCU preset: its actions and feedbacks exist', () => {
	const { structure, presets } = presetDefinitions(S)
	const actions = actionDefinitions(
		S,
		async () => {},
		null,
		() => {},
	)
	const feedbacks = feedbackDefinitions({ state: S })
	const ids = structure.filter((s) => s.id.startsWith('ccu_')).flatMap((s) => s.definitions.flatMap((d) => d.presets))
	assert.deepEqual(
		structure.filter((s) => s.id.startsWith('ccu_')).map((s) => s.name),
		['CCU Select', 'CCU Exposure', 'CCU White & Paint', 'CCU Tools'],
	)
	assert.ok(ids.length > 50)
	assert.equal(new Set(ids).size, ids.length)
	for (const id of ids) {
		const p = presets[id]
		assert.ok(p, id)
		for (const a of p.steps[0].down) assert.ok(actions[a.actionId], `${id}: action ${a.actionId}`)
		for (const f of p.feedbacks) assert.ok(feedbacks[f.feedbackId], `${id}: feedback ${f.feedbackId}`)
	}
	assert.ok(presets.ccu_cam_1 && presets.ccu_cam_2)
	assert.equal(presets.ccu_cam_2.steps[0].down[0].options.camera, '4')
	assert.ok(presets.ccu_iris_up.style.png64.length > 100)
	// no cameras: no select page, tools still there
	const empty = presetDefinitions({ inputs: [] })
	assert.ok(!empty.structure.some((s) => s.id === 'ccu_select'))
	assert.ok(empty.structure.some((s) => s.id === 'ccu_tools'))
})

test('actions send the exact API call', async () => {
	const sent = []
	const a = actionDefinitions(
		S,
		async (fn, p) => sent.push([fn, p]),
		null,
		() => {},
	)
	const run = async (id, options) => {
		sent.length = 0
		await a[id].callback({ options })
		return sent[0]
	}
	assert.deepEqual(await run('ccu_select', { camera: '4' }), ['CCUSelect', { input: '4' }])
	assert.deepEqual(await run('ccu_set', { control: 'iris', value: '2.8', camera: '3' }), [
		'CCUSet',
		{ input: '3', value: 'iris,2.8' },
	])
	assert.deepEqual(await run('ccu_set', { control: 'masterblack', value: '-10', camera: '' }), [
		'CCUSet',
		{ input: '', value: 'masterblack,-10' },
	])
	assert.deepEqual(await run('ccu_step', { control: 'gain', dir: 'up', steps: 1, camera: '' }), [
		'CCUStep',
		{ input: '', value: 'gain,up' },
	])
	assert.deepEqual(await run('ccu_step', { control: 'wb', dir: 'down', steps: 3, camera: '4' }), [
		'CCUStep',
		{ input: '4', value: 'wb,down,3' },
	])
	assert.deepEqual(await run('ccu_awb', { camera: '' }), ['CCUAWB', { input: '' }])
	assert.deepEqual(await run('ccu_abb', { camera: '3' }), ['CCUABB', { input: '3' }])
	assert.deepEqual(await run('ccu_af', { camera: '3' }), ['CCUAF', { input: '3' }])
	assert.deepEqual(await run('ccu_call', { camera: '4' }), ['CCUCall', { input: '4' }])
	assert.deepEqual(await run('ccu_bars', { camera: '', mode: 'toggle' }), ['CCUBars', { input: '', value: 'toggle' }])
	assert.deepEqual(await run('ccu_detail', { camera: '3', mode: 'on' }), ['CCUDetail', { input: '3', value: 'on' }])
	assert.deepEqual(await run('ccu_knee', { camera: '3', mode: 'off' }), ['CCUKnee', { input: '3', value: 'off' }])
	assert.deepEqual(await run('ccu_auto_iris', { camera: '', mode: 'toggle' }), [
		'CCUAutoIris',
		{ input: '', value: 'toggle' },
	])
	assert.deepEqual(await run('ccu_panel_active', { mode: 'off' }), ['CCUPanelActive', { value: 'off' }])
	assert.deepEqual(await run('ccu_coarse', { mode: 'toggle' }), ['CCUCoarse', { value: 'toggle' }])
	assert.deepEqual(await run('ccu_scene', { mode: 'recall', scene: 2, camera: '' }), [
		'CCUScene',
		{ input: '', value: 'recall,2' },
	])
	assert.deepEqual(await run('ccu_scene', { mode: 'store', scene: 6, camera: '3' }), [
		'CCUScene',
		{ input: '3', value: 'store,6' },
	])
})

test('camera dropdowns: "Selected camera" first, then CAM n · name', () => {
	const a = actionDefinitions(
		S,
		async () => {},
		null,
		() => {},
	)
	assert.deepEqual(a.ccu_awb.options[0].choices, [
		{ id: '', label: 'Selected camera' },
		{ id: '3', label: 'CAM 1 · Cam A' },
		{ id: '4', label: 'CAM 2 · Cam B' },
	])
	assert.equal(a.ccu_select.options[0].default, '3')
})
