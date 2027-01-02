// CCU presets (HongMix 2.9.6+): CAM select keys, ▲/▼ keys per control, tools. Dark broadcast look, orange accent.
import { combineRgb } from '@companion-module/base'
import { ARROW_DOWN, ARROW_UP } from './ccu-icons.js'
import { ccuCameras } from './state.js'

const WHITE = combineRgb(255, 255, 255)
const BLACK = combineRgb(0, 0, 0)
const KEY = combineRgb(16, 16, 16)
const GREYKEY = combineRgb(55, 55, 55)
const GREYTEXT = combineRgb(90, 90, 90)
const RED = combineRgb(200, 0, 0)
const DARKRED = combineRgb(90, 0, 0)
const GREEN = combineRgb(0, 160, 0)
const ORANGE = combineRgb(255, 140, 30)
const CH = { r: combineRgb(255, 70, 70), g: combineRgb(60, 220, 60), b: combineRgb(90, 140, 255) }

/** Which variable shows a control's value on its key (controls without one only show their name). */
const VALUE_VAR = {
	iris: 'ccu_iris',
	gain: 'ccu_gain',
	shutter: 'ccu_shutter',
	nd: 'ccu_nd',
	wb: 'ccu_wb',
	tint: 'ccu_tint',
	masterblack: 'ccu_master_black',
	saturation: 'ccu_sat',
	contrast: 'ccu_contrast',
	hue: 'ccu_hue',
}

const greyIfLacking = (control) => ({
	feedbackId: 'ccu_unsupported',
	options: { control, camera: '' },
	style: { color: GREYTEXT, bgcolor: KEY },
})

/** One ▲ or ▼ key: arrow on top, name and the selected camera's value below. */
function stepKey(control, dir, label, color = WHITE) {
	const v = VALUE_VAR[control]
	return {
		type: 'simple',
		name: `${label} ${dir === 'up' ? '▲' : '▼'}`,
		style: {
			text: v ? `${label}\n$(hongmix:${v})` : label,
			size: label.split(' ').some((w) => w.length > 6) ? '12' : /^GAMMA /.test(label) ? '13' : '14', // one line: the arrow is above it
			color,
			bgcolor: KEY,
			alignment: 'center:bottom',
			png64: dir === 'up' ? ARROW_UP : ARROW_DOWN,
			pngalignment: 'center:center',
		},
		steps: [{ down: [{ actionId: 'ccu_step', options: { control, dir, steps: 1, camera: '' } }], up: [] }],
		feedbacks: [greyIfLacking(control)],
	}
}

/** A plain text key. `on`: [feedbackId, options] that turns it orange. */
function toolKey(name, text, actionId, options = {}, on, base = {}) {
	return {
		type: 'simple',
		name,
		style: { text, size: '14', color: WHITE, bgcolor: KEY, ...base },
		steps: [{ down: [{ actionId, options }], up: [] }],
		feedbacks: on ? [{ feedbackId: on, options: { camera: '' }, style: { bgcolor: ORANGE, color: BLACK } }] : [],
	}
}

/** Adds the CCU presets to `p` (presets by id) and their groups to `S` (the structure). */
export function addCcuPresets(state, p, S) {
	const pair = (id, control, label, color) => {
		p[`ccu_${id}_up`] = stepKey(control, 'up', label, color)
		p[`ccu_${id}_down`] = stepKey(control, 'down', label, color)
		return { id: `ccu_${id}`, type: 'simple', name: label, presets: [`ccu_${id}_up`, `ccu_${id}_down`] }
	}

	// CAM select keys: big number + name; orange = selected, green = Preview, red = Program (tally wins)
	const cams = ccuCameras(state)
	const camKeys = cams.map((cam) => {
		const n = cam.cam,
			o = { camera: String(cam.input) }
		const fbk = (feedbackId, color, text) => ({
			feedbackId,
			options: o,
			styleOverrides: [
				{ elementId: 'bg', elementProperty: 'color', override: color },
				{ elementId: 'num', elementProperty: 'color', override: text },
				{ elementId: 'name', elementProperty: 'color', override: text },
			],
		})
		p[`ccu_cam_${n}`] = {
			type: 'layered',
			name: `Select CAM ${n}`,
			elements: [
				{ type: 'box', id: 'bg', color: KEY },
				{ type: 'text', id: 'num', text: String(n), y: 4, height: 56, weight: 'bold', color: WHITE },
				{ type: 'text', id: 'name', text: `$(hongmix:ccu${n}_name)`, y: 62, height: 30, color: WHITE },
			],
			feedbacks: [
				fbk('ccu_selected', ORANGE, BLACK),
				fbk('ccu_tally_preview', GREEN, WHITE),
				fbk('ccu_tally_program', RED, WHITE),
			],
			steps: [{ down: [{ actionId: 'ccu_select', options: { camera: String(cam.input) } }], up: [] }],
		}
		return `ccu_cam_${n}`
	})
	if (camKeys.length) {
		S.push({
			id: 'ccu_select',
			name: 'CCU Select',
			description: 'One key per CCU camera: orange = selected, green = Preview, red = Program',
			definitions: [{ id: 'ccu_cams', type: 'simple', name: 'Cameras', presets: camKeys }],
		})
	}

	S.push({
		id: 'ccu_exposure',
		name: 'CCU Exposure',
		description: 'Step the selected camera. A key turns grey when the camera lacks that control',
		definitions: [
			pair('iris', 'iris', 'IRIS'),
			pair('gain', 'gain', 'GAIN'),
			pair('shutter', 'shutter', 'SHUTTER'),
			pair('nd', 'nd', 'ND'),
			pair('masterblack', 'masterblack', 'M.BLACK'),
		],
	})

	const rgb = (id, base, label) =>
		['r', 'g', 'b'].map((ch) => pair(`${id}${ch}`, `${base}${ch}`, `${label} ${ch.toUpperCase()}`, CH[ch]))
	S.push({
		id: 'ccu_paint',
		name: 'CCU White & Paint',
		description: 'White balance, tint, white / gamma / black per colour, saturation, contrast, hue',
		definitions: [
			pair('wb', 'wb', 'WB'),
			pair('tint', 'tint', 'TINT'),
			...rgb('white', 'white', 'WHITE'),
			...rgb('gamma', 'gamma', 'GAMMA'),
			...rgb('black', 'black', 'BLACK'),
			pair('sat', 'saturation', 'SAT'),
			pair('contrast', 'contrast', 'CONTR'),
			pair('hue', 'hue', 'HUE'),
		],
	})

	p.ccu_awb = toolKey('Auto white balance', 'AWB', 'ccu_awb', { camera: '' })
	p.ccu_abb = toolKey('Auto black balance', 'ABB', 'ccu_abb', { camera: '' })
	p.ccu_af = toolKey('Autofocus', 'AF', 'ccu_af', { camera: '' })
	p.ccu_call = toolKey('CALL (blinks the CAM key)', 'CALL', 'ccu_call', { camera: '' }, undefined, { bgcolor: DARKRED })
	p.ccu_call.feedbacks = [{ feedbackId: 'ccu_calling', options: { camera: '' }, style: { bgcolor: RED, color: WHITE } }]
	const toggle = (id, text, actionId, feedbackId) => {
		p[`ccu_${id}`] = toolKey(text.replace('\n', ' '), text, actionId, { camera: '', mode: 'toggle' }, feedbackId)
		return `ccu_${id}`
	}
	const tools = [
		'ccu_awb',
		'ccu_abb',
		'ccu_af',
		'ccu_call',
		toggle('bars', 'BARS', 'ccu_bars', 'ccu_bars'),
		toggle('detail', 'DETAIL', 'ccu_detail', 'ccu_detail'),
		toggle('knee', 'KNEE', 'ccu_knee', 'ccu_knee'),
		toggle('auto_iris', 'AUTO\nIRIS', 'ccu_auto_iris', 'ccu_auto_iris'),
	]
	p.ccu_panel_active = {
		type: 'simple',
		name: 'PANEL ACTIVE / LOCKED (orange = active)',
		style: { text: 'PANEL\n$(hongmix:ccu_panel)', size: '14', color: GREYTEXT, bgcolor: GREYKEY },
		steps: [{ down: [{ actionId: 'ccu_panel_active', options: { mode: 'toggle' } }], up: [] }],
		feedbacks: [{ feedbackId: 'ccu_panel_active', options: {}, style: { bgcolor: ORANGE, color: BLACK } }],
	}
	p.ccu_coarse = {
		type: 'simple',
		name: 'COARSE (4 steps at a time)',
		style: { text: 'COARSE', size: '14', color: WHITE, bgcolor: KEY },
		steps: [{ down: [{ actionId: 'ccu_coarse', options: { mode: 'toggle' } }], up: [] }],
		feedbacks: [{ feedbackId: 'ccu_coarse', options: {}, style: { bgcolor: ORANGE, color: BLACK } }],
	}
	const scenes = [1, 2, 3, 4, 5, 6].map((n) => {
		p[`ccu_scene_${n}`] = toolKey(`Recall scene ${n}`, `SCENE\n${n}`, 'ccu_scene', {
			mode: 'recall',
			scene: n,
			camera: '',
		})
		return `ccu_scene_${n}`
	})
	S.push({
		id: 'ccu_tools',
		name: 'CCU Tools',
		description: 'One-push AWB / ABB / AF, CALL, switches, panel lock, COARSE and scenes 1–6',
		definitions: [
			{ id: 'ccu_tools_main', type: 'simple', name: 'Tools', presets: tools },
			{ id: 'ccu_tools_panel', type: 'simple', name: 'Panel', presets: ['ccu_panel_active', 'ccu_coarse'] },
			{ id: 'ccu_tools_scenes', type: 'simple', name: 'Scenes (recall)', presets: scenes },
		],
	})
}
