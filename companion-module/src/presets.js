import { combineRgb } from '@companion-module/base'

const WHITE = combineRgb(255, 255, 255)
const BLACK = combineRgb(0, 0, 0)
const DARK = combineRgb(30, 30, 30)
const RED = combineRgb(200, 0, 0)
const GREEN = combineRgb(0, 160, 0)
const YELLOW = combineRgb(230, 190, 0)
const ORANGE = combineRgb(255, 140, 0)

/** An option value Companion works out per button, e.g. from the template's local variable. */
const expr = (value) => ({ isExpression: true, value })

const simple = (name, text, actionId, options = {}, feedbacks = [], size = '14', localVariables) => ({
	type: 'simple',
	name,
	style: { text, size, color: WHITE, bgcolor: DARK },
	steps: [{ down: [{ actionId, options }], up: [] }],
	feedbacks,
	...(localVariables ? { localVariables } : {}),
})
const local = (variableName, startupValue) => ({ variableType: 'simple', variableName, startupValue })

/**
 * SDK 2 presets: { structure, presets }. Repeating buttons (one per input, cue, scene, message) are one
 * template preset + a template group, so Companion 5.1 can keep placed buttons linked to the module.
 * Preset ids must stay stable across versions: linked buttons find their preset by id.
 */
export function presetDefinitions(state) {
	const inputs = state?.inputs ?? []
	const p = {}
	const S = []

	p.cut = simple('Cut', 'CUT', 'cut', {}, [], '18')
	p.auto = simple('Auto', 'AUTO', 'transition', { n: '1' }, [], '18')
	p.ftb = simple('FTB', 'FTB', 'ftb', {}, [{ feedbackId: 'ftb', options: {}, style: { bgcolor: RED } }])
	S.push({ id: 'switching', name: 'Switching', definitions: ['cut', 'auto', 'ftb'] })

	const byInput = expr('$(local:input)')
	const inputName = '$(hongmix:input_$(local:input)_name)'
	p.pvw = simple('Input to Preview', inputName, 'preview_input', { input: byInput }, [
		{ feedbackId: 'program', options: { input: byInput }, style: { bgcolor: RED } },
		{ feedbackId: 'preview', options: { input: byInput }, style: { bgcolor: GREEN } },
	], 'auto', [local('input', 1)])
	p.pgm = simple('Input to Program (cut)', inputName, 'program_input', { input: byInput }, [
		{ feedbackId: 'program', options: { input: byInput }, style: { bgcolor: RED } },
	], 'auto', [local('input', 1)])
	const perInput = inputs.map((i) => ({ name: `${i.number}. ${i.name}`, value: i.number }))
	S.push({
		id: 'inputs',
		name: 'Inputs',
		description: 'One button per input; red = Program, green = Preview',
		definitions: [
			{ id: 'preview', type: 'template', name: 'Preview', presetId: 'pvw', templateVariableName: 'input', templateValues: perInput },
			{ id: 'program', type: 'template', name: 'Program (cut)', presetId: 'pgm', templateVariableName: 'input', templateValues: perInput },
		],
	})

	// PTZ: follow the person nearest the middle; yellow while tracking
	p.ptz_track = simple('PTZ Track (toggle)', `TRACK\n${inputName}`, 'ptz_track', { input: byInput, mode: 'Toggle' }, [
		{ feedbackId: 'ptz_tracking', options: { input: byInput }, style: { bgcolor: YELLOW, color: BLACK } },
	], 'auto', [local('input', 1)])
	S.push({
		id: 'ptz',
		name: 'PTZ',
		description: 'Track a person with a PTZ camera; yellow = tracking',
		definitions: [
			{ id: 'ptz_track_t', type: 'template', name: 'Track', presetId: 'ptz_track', templateVariableName: 'input', templateValues: perInput },
		],
	})

	for (let ch = 1; ch <= 4; ch++) {
		p[`ovl${ch}`] = simple(`Overlay ${ch} out (red = on)`, `OVL ${ch}\nOUT`, 'function', { fn: `OverlayInput${ch}Out`, input: '', value: '' },
			[{ feedbackId: 'overlay', options: { channel: String(ch) }, style: { bgcolor: RED } }])
	}
	S.push({ id: 'overlays', name: 'Overlays', definitions: ['ovl1', 'ovl2', 'ovl3', 'ovl4'] })

	p.rec = simple('Recording', 'REC', 'recording', {}, [{ feedbackId: 'recording', options: {}, style: { bgcolor: RED } }])
	p.stream = simple('Streaming', 'STREAM', 'streaming', {}, [
		{ feedbackId: 'streaming', options: {}, style: { bgcolor: RED } },
		{ feedbackId: 'stream_disconnected', options: {}, style: { bgcolor: ORANGE, color: BLACK } },
	])
	S.push({ id: 'outputs', name: 'Outputs', definitions: ['rec', 'stream'] })

	// Video Cue: GO shows the next cue, with a bar that runs down while a cue plays. Player 1 keeps its ids and
	// variable names (placed buttons stay linked); players 2, 3, … get their own group (vc2_go, $(hongmix:vc2_…)).
	const videoCue = (n, cueNames) => {
		const id = n === 1 ? 'vc' : `vc${n}`, v = (name) => `$(hongmix:${id}_${name})`
		const o = n === 1 ? {} : { player: n }
		p[`${id}_go`] = {
			type: 'layered',
			name: 'GO (next cue + progress bar)',
			elements: [
				{ type: 'box', id: 'bg', color: DARK },
				{ type: 'text', id: 'go', text: 'GO', y: 4, height: 34, weight: 'bold', color: WHITE },
				{ type: 'text', id: 'next', text: v('next_name'), y: 36, height: 44, color: WHITE },
				{
					type: 'gauge', id: 'progress', x: 6, y: 84, width: 88, height: 9,
					value: expr(v('progress')), min: 0, max: 100, orientation: 'horizontal',
					enabled: expr(`${v('progress')} > 0`),
				},
			],
			feedbacks: [{ feedbackId: 'vc_live', options: o, styleOverrides: [{ elementId: 'bg', elementProperty: 'color', override: RED }] }],
			steps: [{ down: [{ actionId: 'vc_go', options: o }], up: [] }],
		}
		p[`${id}_live`] = simple('On air + time left (press = STOP)', `${v('live_name')}\n${v('remaining')}`, 'vc_stop', o,
			[{ feedbackId: 'vc_live', options: o, style: { bgcolor: RED } }], 'auto')
		p[`${id}_prev`] = simple('Previous cue', '◀ CUE', 'vc_previous', o)
		p[`${id}_next`] = simple('Next cue', 'CUE ▶', 'vc_next', o)
		p[`${id}_panic`] = simple('Panic', 'PANIC', 'vc_panic', o)
		const byCue = expr('$(local:cue)')
		p[`${id}_cue`] = simple('Select cue', `$(hongmix:${id}_cue_$(local:cue)_name)`, 'vc_select', { cue: byCue, ...o }, [
			{ feedbackId: 'vc_cue_live', options: { cue: byCue, ...o }, style: { bgcolor: RED } },
			{ feedbackId: 'vc_cue_next', options: { cue: byCue, ...o }, style: { bgcolor: GREEN } },
		], 'auto', [local('cue', 1)])
		S.push({
			id: n === 1 ? 'videocue' : `videocue${n}`,
			name: n === 1 ? 'Video Cue' : `Video Cue ${n}`,
			definitions: [
				{ id: `${id}_transport`, type: 'simple', name: 'Transport', presets: ['go', 'live', 'prev', 'next', 'panic'].map((k) => `${id}_${k}`) },
				{ id: `${id}_cues`, type: 'template', name: 'Cues', presetId: `${id}_cue`, templateVariableName: 'cue',
					templateValues: cueNames.map((name, k) => ({ name, value: k + 1 })) },
			],
		})
	}
	videoCue(1, state?.videoCue?.cues ?? [])
	for (const pl of (state?.videoCuePlayers ?? []).filter((x) => x.player > 1)) videoCue(pl.player, pl.cues ?? [])

	// MultiLayouts: one template, a group per MultiLayout input
	const mls = state?.multiLayouts ?? []
	const byScene = expr('$(local:scene)')
	if (mls.length) p.ml_scene = simple('Take scene', '$(hongmix:ml$(local:ml)_scene_$(local:scene)_name)', 'ml_scene', { input: expr('$(local:ml)'), scene: byScene },
		[{ feedbackId: 'ml_scene', options: { input: expr('$(local:ml)'), scene: byScene }, style: { bgcolor: RED } }],
		'auto', [local('ml', 1), local('scene', 1)])
	if (mls.length) {
		S.push({
			id: 'multilayouts',
			name: 'MultiLayouts',
			definitions: mls.map((m) => ({
				id: `ml${m.input}`, type: 'template', name: m.name, presetId: 'ml_scene', templateVariableName: 'scene',
				templateValues: m.scenes.map((name, k) => ({ name, value: k + 1 })), commonVariableValues: { ml: m.input },
			})),
		})
	}

	// Talent Cue: the timer on the key with a ring that fills up, colour by phase
	const phase = (ph, color) => ({ feedbackId: 'talent_phase', options: { phase: ph }, styleOverrides: [{ elementId: 'bg', elementProperty: 'color', override: color }] })
	p.talent_timer = {
		type: 'layered',
		name: 'Timer start / pause (time + ring)',
		elements: [
			{ type: 'box', id: 'bg', color: DARK },
			{ type: 'gauge', id: 'ring', x: 6, y: 6, width: 88, height: 88, orientation: 'ring', ringWidth: 8,
				value: expr('$(hongmix:talent_progress)'), min: 0, max: 100 },
			{ type: 'text', id: 'time', text: '$(hongmix:talent_time)', x: 15, y: 25, width: 70, height: 50, weight: 'bold', color: WHITE },
		],
		feedbacks: [
			{ feedbackId: 'talent_running', options: {}, styleOverrides: [{ elementId: 'bg', elementProperty: 'color', override: GREEN }] },
			phase('warning', ORANGE),
			phase('critical', RED),
			phase('overtime', RED),
		],
		steps: [{ down: [{ actionId: 'talent_start_pause', options: {} }], up: [] }],
	}
	p.talent_reset = simple('Reset', 'RESET', 'talent_reset')
	p.talent_plus = simple('+1 minute', '+1′', 'talent_add', { seconds: 60 })
	p.talent_minus = simple('-1 minute', '−1′', 'talent_add', { seconds: -60 })
	p.talent_hide = simple('Hide message', 'HIDE MSG', 'talent_message', { message: '0' })
	p.talent_blackout = simple('Blackout', 'BLACK\nOUT', 'talent_blackout')
	const byMessage = expr('$(local:message)')
	p.talent_msg = simple('Show message', '$(hongmix:talent_msg_$(local:message))', 'talent_message', { message: byMessage },
		[{ feedbackId: 'talent_message', options: { message: byMessage }, style: { bgcolor: YELLOW, color: BLACK } }],
		'auto', [local('message', 1)])
	const messages = (state?.talent?.messages ?? []).map((text, k) => ({ name: text, value: k + 1 }))
	S.push({
		id: 'talent',
		name: 'Talent Cue',
		definitions: [
			{ id: 'talent_timer', type: 'simple', name: 'Timer', presets: ['talent_timer', 'talent_reset', 'talent_plus', 'talent_minus', 'talent_hide', 'talent_blackout'] },
			{ id: 'talent_messages', type: 'template', name: 'Messages', presetId: 'talent_msg', templateVariableName: 'message', templateValues: messages },
		],
	})

	p.changes_mode = simple('Direct live / On take', 'ON TAKE', 'changes_mode', {},
		[{ feedbackId: 'changes_on_take', options: {}, style: { bgcolor: YELLOW, color: BLACK } }])
	p.changes_apply = simple('Apply waiting changes', 'APPLY\n$(hongmix:held_changes)', 'changes_apply', {},
		[{ feedbackId: 'changes_waiting', options: {}, style: { bgcolor: YELLOW, color: BLACK } }])
	S.push({ id: 'changes', name: 'Changes (On take)', definitions: ['changes_mode', 'changes_apply'] })

	return { structure: S, presets: p }
}
