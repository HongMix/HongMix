import { combineRgb } from '@companion-module/base'
import { addCcuPresets } from './ccu-presets.js'
import { FEATURES } from './features.js'

const WHITE = combineRgb(255, 255, 255)
const BLACK = combineRgb(0, 0, 0)
const DARK = combineRgb(30, 30, 30)
const RED = combineRgb(200, 0, 0)
const GREEN = combineRgb(0, 160, 0)
const YELLOW = combineRgb(230, 190, 0)
const ORANGE = combineRgb(255, 140, 0)
const BLUE = combineRgb(43, 134, 255)

/** An option value Companion works out per button, e.g. from the template's local variable. */
const expr = (value) => ({ isExpression: true, value })

const simple = (name, text, actionId, options = {}, feedbacks = [], size = '14', localVariables) => ({
	type: 'simple',
	name,
	style: { text, size: noBreak(text, size), color: WHITE, bgcolor: DARK },
	steps: [{ down: [{ actionId, options }], up: [] }],
	feedbacks,
	...(localVariables ? { localVariables } : {}),
})
export const units = (w) => [...w].reduce((n, c) => n + (/[MWmw]/.test(c) ? 1.35 : /[A-Z]/.test(c) ? 1.15 : /[iljtfr/ ]/.test(c) ? 0.6 : 1), 0)
/** The size asked for, or a smaller one where a word of the label itself would be broken ("INTERCO-M"). */
export function noBreak(text, size) {
	const words = text.replace(/\$\([^)]*\)/g, '').split(/\s+/)
	return size !== 'auto' && words.some((w) => units(w) * (Number(size) || 14) > 110) ? fitSize(words.join(' ')) : size
}
/** Font size for a long label: no word breaks in the middle and all lines fit on a 72 px key. */
export function fitSize(text) {
	const words = text.split(/\s+/)
	for (const size of [14, 13, 12, 11, 10, 9, 8]) {
		const wide = 110 / size // what fits on one line
		if (words.some((w) => units(w) > wide)) continue
		let lines = 1
		let at = 0
		for (const w of words) {
			const u = units(w)
			if (at && at + 0.6 + u > wide) { lines++; at = u } else at += (at ? 0.6 : 0) + u
		}
		if (lines * size * 1.2 <= 58) return String(size)
	}
	return '8'
}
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

	// Turn On Features (HongMix 3.0.1+): the window, and one "turn on & open" button per feature
	// (green = on, orange = in use: can't be turned off). The module never turns anything off.
	p.features_window = simple('Turn On Features window', 'FEATURES', 'api_FeaturesWindow', {}, [], fitSize('FEATURES'))
	S.push({
		id: 'features',
		name: 'Turn On Features',
		description: 'Turn on & open a tool (green = on, orange = in use, locked against turning off)',
		definitions: ['features_window', ...FEATURES.filter((f) => !f.label.endsWith('(labs)')).map((f) => {
			const id = `feature_${f.id}`
			p[id] = simple(f.label, f.label.replace(/ \(labs\)$/, ''), 'api_FeatureOpen', { value: f.id }, [
				{ feedbackId: 'feature_on', options: { feature: f.id }, style: { bgcolor: GREEN } },
				{ feedbackId: 'feature_locked', options: { feature: f.id }, style: { bgcolor: ORANGE, color: BLACK } },
			], fitSize(f.label))
			return id
		})],
	})

	// Phone intercom (HongMix 3.0.7+). The big key per number: its tally, hold to talk (blue), blinks yellow for a call,
	// dim while nobody is connected. The word on it says the same as the color.
	const byN = expr('$(local:number)')
	const seats = (state?.intercom?.seats ?? []).filter((s) => s.number > 0)
	const perSeat = (seats.length ? seats : [1, 2, 3, 4].map((number) => ({ number })))
		.map((s) => ({ name: `${s.number}. ${s.name || s.role || 'number ' + s.number}`, value: s.number }))
	const n = '$(local:number)'
	const seatKey = (name, text, actionId, options, feedbacks, size = 'auto') => simple(name, text, actionId, options, feedbacks, size, [local('number', 1)])
	const on = (feedbackId, style, options = { number: byN }) => ({ feedbackId, options, style })
	const offline = on('intercom_offline', { bgcolor: combineRgb(20, 20, 20), color: combineRgb(110, 110, 110) })
	const calling = on('intercom_call_from', { bgcolor: YELLOW, color: BLACK }, { number: byN, blink: true })
	const talking = on('intercom_talking', { bgcolor: BLUE, color: WHITE }), air = on('intercom_program', { bgcolor: RED, color: WHITE }), next = on('intercom_preview', { bgcolor: GREEN, color: WHITE })
	const face = `${n} $(hongmix:intercom_${n}_name)\n$(hongmix:intercom_${n}_status)`
	p.intercom_talk = seatKey('Intercom: hold to talk', face, 'intercom_hold', { number: byN }, [next, air, offline, talking, calling])
	p.intercom_talk.steps[0].up = [{ actionId: 'intercom_release', options: { number: byN } }]
	p.intercom_latch = seatKey('Intercom: talk on / off', `${face}\nON/OFF`, 'api_IntercomTalk', { value: byN }, [next, air, offline, talking, calling])
	p.intercom_call = seatKey('Intercom: call', `CALL\n${n}`, 'api_IntercomCall', { value: byN }, [offline], '18')
	p.intercom_answer = seatKey('Intercom: answer this number', `ANSWER\n${n}`, 'api_IntercomReply', { value: byN }, [calling], '14')
	p.intercom_listen = seatKey('Intercom: listen on / off (orange = off)', `LISTEN\n${n}`, 'intercom_listen', { number: byN, mode: 'toggle' }, [
		offline, on('intercom_not_heard', { bgcolor: ORANGE, color: BLACK }),
	], '14')
	for (const [id, step, word] of [['up', 5, 'VOL +'], ['down', -5, 'VOL -']]) {
		p[`intercom_vol_${id}`] = seatKey(`Intercom: volume ${step > 0 ? 'up' : 'down'}`, `${word}\n${n}: $(hongmix:intercom_${n}_volume)`, 'intercom_volume_step',
			{ number: byN, step }, [], '14')
	}
	p.intercom_tally = seatKey('Intercom: tally of this number', face, 'api_IntercomWindow', {}, [
		on('intercom_preview', { bgcolor: GREEN }), on('intercom_program', { bgcolor: RED }),
	])
	for (const [who, word] of [['all', 'ALL'], ['directors', 'DIRECTORS']]) {
		const blue = { feedbackId: 'intercom_talking', options: { number: who }, style: { bgcolor: BLUE } }
		p[`intercom_talk_${who}`] = simple(`Intercom: hold to talk to ${who}`, `TALK\n${word}`, 'intercom_hold', { number: who }, [blue])
		p[`intercom_talk_${who}`].steps[0].up = [{ actionId: 'intercom_release', options: { number: who } }]
		p[`intercom_latch_${who}`] = simple(`Intercom: talk to ${who}, on / off`, `TALK\n${word}\nON/OFF`, 'api_IntercomTalk', { value: who }, [blue], '13')
		p[`intercom_call_${who}`] = simple(`Intercom: call ${who}`, `CALL\n${word}`, 'api_IntercomCall', { value: who })
	}
	const orange = (feedbackId) => ({ feedbackId, options: {}, style: { bgcolor: ORANGE, color: BLACK } })
	const waits = { feedbackId: 'intercom_calling', options: {}, style: { bgcolor: YELLOW, color: BLACK } }
	p.intercom_reply = simple('Intercom: answer the newest call (yellow = someone calls)', 'ANSWER\n$(hongmix:intercom_calling_number) $(hongmix:intercom_calling_name)', 'api_IntercomReply', {}, [waits], 'auto')
	p.intercom_clear = simple('Intercom: clear the calls without answering', 'CLEAR\nCALLS\n$(hongmix:intercom_calls)', 'api_IntercomCallClear', {}, [waits])
	p.intercom_off = simple('Intercom: stop talking to everyone (shows who I talk to)', 'TALK OFF\n$(hongmix:intercom_talking_to)', 'api_IntercomTalkOff', {}, [], 'auto')
	p.intercom_mic = simple('Intercom: my microphone off / on (orange = off)', 'MY MIC\nOFF', 'api_IntercomMicMute', { value: 'toggle' }, [orange('intercom_mic_muted')])
	p.intercom_sound = simple('Intercom: all intercom sound off / on (orange = off)', 'SOUND\nOFF', 'api_IntercomSoundMute', { value: 'toggle' }, [orange('intercom_sound_muted')])
	p.intercom_picture = simple('Intercom: the picture for phones off / on (orange = off)', 'PHONE\nPICTURE\nOFF', 'api_IntercomPicture', { value: 'toggle' }, [orange('intercom_picture_off')], '13')
	p.intercom_window = simple('Intercom: open the window (lighter = running)', 'INTERCOM\n$(hongmix:intercom_connected) IN', 'api_IntercomWindow', {}, [
		{ feedbackId: 'intercom_on', options: {}, style: { bgcolor: combineRgb(55, 55, 55) } },
	], '13')
	const seatGroup = (id, name) => ({ id: `${id}_t`, type: 'template', name, presetId: id, templateVariableName: 'number', templateValues: perSeat })
	S.push({
		id: 'intercom',
		name: 'Intercom',
		description: 'Phone intercom, one key per number: its tally, blue = I talk, blinking yellow = calling, dim = not connected',
		definitions: [
			seatGroup('intercom_talk', 'Hold to talk'),
			{ id: 'intercom_everyone', type: 'simple', name: 'Everyone and directors', presets: ['all', 'directors'].flatMap((w) => [`intercom_talk_${w}`, `intercom_latch_${w}`, `intercom_call_${w}`]) },
			{ id: 'intercom_mine', type: 'simple', name: 'Answer, mute, window', presets: ['reply', 'clear', 'off', 'mic', 'sound', 'picture', 'window'].map((k) => `intercom_${k}`) },
			seatGroup('intercom_latch', 'Talk on / off'), seatGroup('intercom_call', 'Call'), seatGroup('intercom_answer', 'Answer'),
			seatGroup('intercom_listen', 'Listen on / off'), seatGroup('intercom_vol_up', 'Volume up'), seatGroup('intercom_vol_down', 'Volume down'),
			seatGroup('intercom_tally', 'Tally'),
		],
	})

	// PTZ: follow the person nearest the middle; yellow while tracking
	p.ptz_track = simple('PTZ Track (toggle)', `TRACK\n${inputName}`, 'ptz_track', { input: byInput, mode: 'Toggle', shot: '', zoom: '' }, [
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

	// Virtual PTZ (HongMix 3.0.0+): per input: take (red = on air), follow toggle (yellow), select (orange);
	// for the selected one: pan / tilt / zoom, persons A–D, presets 1–4
	const vptzList = state?.virtualPTZ ?? []
	const byV = expr('$(local:vptz)')
	const vName = '$(hongmix:input_$(local:vptz)_name)'
	p.vptz_take = simple('Virtual PTZ: to Preview (red = on air)', `${vName}\n$(hongmix:vptz_$(local:vptz)_status)`, 'preview_input', { input: byV }, [
		{ feedbackId: 'vptz_on_air', options: { input: byV }, style: { bgcolor: RED } },
		{ feedbackId: 'preview', options: { input: byV }, style: { bgcolor: GREEN } },
	], 'auto', [local('vptz', 1)])
	p.vptz_follow = simple('Virtual PTZ: auto-follow toggle (yellow = on)', `FOLLOW\n${vName}`, 'vptz_follow', { input: byV, mode: 'OnOff' }, [
		{ feedbackId: 'vptz_following', options: { input: byV }, style: { bgcolor: YELLOW, color: BLACK } },
	], 'auto', [local('vptz', 1)])
	p.vptz_select = simple('Virtual PTZ: select (orange = selected)', `SELECT\n${vName}`, 'vptz_select', { input: byV }, [
		{ feedbackId: 'vptz_selected', options: { input: byV }, style: { bgcolor: ORANGE, color: BLACK } },
	], 'auto', [local('vptz', 1)])
	const VPTZ_KEYS = { left: '◀ PAN', right: 'PAN ▶', up: '▲ TILT', down: 'TILT ▼', in: 'ZOOM +', out: 'ZOOM −' }
	for (const [dir, text] of Object.entries(VPTZ_KEYS)) {
		p[`vptz_${dir}`] = simple(`Virtual PTZ (selected): ${text}`, text, 'vptz_move', { input: '', dir, step: 0.1 })
	}
	for (const f of ['A', 'B', 'C', 'D']) {
		p[`vptz_face_${f}`] = simple(`Virtual PTZ (selected): follow person ${f}`, `FOLLOW\n${f}`, 'vptz_follow_face', { input: '', face: f }, [
			{ feedbackId: 'vptz_face', options: { input: '', face: f }, style: { bgcolor: GREEN } },
		])
	}
	for (let n = 1; n <= 4; n++) p[`vptz_preset${n}`] = simple(`Virtual PTZ (selected): preset ${n}`, `PRESET\n${n}`, 'vptz_preset', { input: '', mode: 'Recall', preset: n })
	p.vptz_sel_name = simple('Virtual PTZ: selected (name, press = follow toggle)', 'VPTZ\n$(hongmix:vptz_selected_name)', 'vptz_follow', { input: '', mode: 'OnOff' }, [
		{ feedbackId: 'vptz_following', options: { input: '' }, style: { bgcolor: YELLOW, color: BLACK } },
	], 'auto')
	const perVptz = vptzList.map((v) => ({ name: `${v.input}. ${v.name}`, value: v.input }))
	S.push({
		id: 'virtualptz',
		name: 'Virtual PTZ',
		description: 'Virtual PTZ inputs (HongMix 3.0.0+). Red = on air, yellow = auto-follow, orange = selected.',
		definitions: [
			{ id: 'vptz_take_t', type: 'template', name: 'To Preview', presetId: 'vptz_take', templateVariableName: 'vptz', templateValues: perVptz },
			{ id: 'vptz_follow_t', type: 'template', name: 'Follow', presetId: 'vptz_follow', templateVariableName: 'vptz', templateValues: perVptz },
			{ id: 'vptz_select_t', type: 'template', name: 'Select', presetId: 'vptz_select', templateVariableName: 'vptz', templateValues: perVptz },
			{ id: 'vptz_selected_keys', type: 'simple', name: 'Selected Virtual PTZ',
				presets: ['vptz_sel_name', 'vptz_left', 'vptz_right', 'vptz_up', 'vptz_down', 'vptz_in', 'vptz_out',
					'vptz_face_A', 'vptz_face_B', 'vptz_face_C', 'vptz_face_D', 'vptz_preset1', 'vptz_preset2', 'vptz_preset3', 'vptz_preset4'] },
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

	// Recording pause (HongMix 3.0.7+): orange = all paused, yellow = some; the text says it with the time
	const pauseKey = (name, word, what, mode, input) => {
		const kind = what === 'Recording' ? 'recording' : 'multicorder'
		return simple(name, `${word}\n$(hongmix:${kind}_paused)`, `${kind}_pause`, kind === 'recording' ? { mode } : { mode, input: input ?? '' }, [
			{ feedbackId: `${kind}_part_paused`, options: {}, style: { bgcolor: YELLOW, color: BLACK } },
			{ feedbackId: `${kind}_paused`, options: {}, style: { bgcolor: ORANGE, color: BLACK } },
		], '13', input ? [local('input', 1)] : undefined)
	}
	p.rec_pause_toggle = pauseKey('Recording: pause / resume all', 'REC\nPAUSE', 'Recording', 'PauseResume')
	p.rec_pause = pauseKey('Recording: pause all', 'PAUSE\nREC', 'Recording', 'Pause')
	p.rec_resume = pauseKey('Recording: resume all', 'RESUME\nREC', 'Recording', 'Resume')
	p.mc_pause_toggle = pauseKey('MultiCorder: pause / resume all', 'MULTI\nPAUSE', 'MultiCorder', 'PauseResume')
	p.mc_pause_input = pauseKey("MultiCorder: pause / resume one input's recording", 'PAUSE\nCAM $(local:input)', 'MultiCorder', 'PauseResume', byInput)
	S.push({
		id: 'rec_pause',
		name: 'Recording Pause',
		description: 'Pause and resume recordings in the same file; orange = paused, with the time',
		definitions: [
			{ id: 'rec_pause_all', type: 'simple', name: 'All recordings', presets: ['rec_pause_toggle', 'rec_pause', 'rec_resume', 'mc_pause_toggle'] },
			{ id: 'rec_pause_one', type: 'template', name: 'One MultiCorder recording', presetId: 'mc_pause_input', templateVariableName: 'input', templateValues: perInput },
		],
	})

	// Video Cue: GO shows the next cue, with a bar that runs down while a cue plays. Player 1 keeps its ids and
	// variable names (placed buttons stay linked); players 2, 3, … get their own group (vc2_go, $(hongmix:vc2_…)).
	const videoCue = (n, cueNames) => {
		const id = n === 1 ? 'vc' : `vc${n}`, v = (name) => `$(hongmix:${id}_${name})`
		const o = { player: n } // every option is written out: Companion 5 skips an action with one missing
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
		p[`${id}_live`] = simple('On air + time left (press = STOP)', `LIVE\n${v('live_name')}\n${v('remaining')}`, 'vc_stop', o,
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

	// ME 2 (HongMix 2.9.6+): a 32-button page (4 rows of 8). Row 1–2: inputs 1–16 to ME 2 Preview
	// (orange = ME 2 Program, green = ME 2 Preview); row 3: CUT, AUTO, overlays 1–4, FTB, follow;
	// row 4: CUT both, AUTO both, Master FTB, ME 2 on/off and input names of ME 2 Program / Preview.
	const me2Pvw = (n) => {
		const id = `me2_pvw${n}`
		p[id] = simple(`ME 2 Preview: input ${n}`, `ME2 ${n}\n$(hongmix:input_${n}_name)`, 'me2_preview_input', { input: String(n) }, [
			{ feedbackId: 'me2_program', options: { input: String(n) }, style: { bgcolor: ORANGE, color: BLACK } },
			{ feedbackId: 'me2_preview', options: { input: String(n) }, style: { bgcolor: GREEN } },
		], 'auto')
		return id
	}
	const me2Inputs = Array.from({ length: 16 }, (_, k) => me2Pvw(k + 1))
	p.me2_cut = simple('ME 2 Cut', 'ME2\nCUT', 'me2_cut', {}, [], '18')
	p.me2_auto = simple('ME 2 Auto', 'ME2\nAUTO', 'me2_auto', {}, [], '18')
	for (let ch = 1; ch <= 4; ch++) {
		p[`me2_ovl${ch}`] = simple(`ME 2 overlay ${ch} (red = on)`, `ME2\nOVL ${ch}`, 'me2_overlay', { channel: String(ch), input: '' }, [
			{ feedbackId: 'state_value', options: { path: `me2.overlays.${ch - 1}.on`, op: 'truthy', value: '' }, style: { bgcolor: RED } },
		])
	}
	p.me2_ftb = simple('ME 2 FTB', 'ME2\nFTB', 'me2_ftb', {}, [{ feedbackId: 'me2_ftb', options: {}, style: { bgcolor: RED } }])
	p.me2_follow = simple('ME 2 follows ME 1 (yellow)', 'ME2\nFOLLOW', 'me2_follow', { mode: 'ME2Follow' },
		[{ feedbackId: 'me2_follow', options: {}, style: { bgcolor: YELLOW, color: BLACK } }])
	p.me2_own = simple('ME 2 own switching', 'ME2\nOWN', 'me2_follow', { mode: 'ME2Own' })
	p.cut_both = simple('Cut both', 'CUT\nBOTH', 'cut_both')
	p.auto_both = simple('Auto both', 'AUTO\nBOTH', 'auto_both')
	p.master_ftb = simple('Master FTB (both MEs)', 'MASTER\nFTB', 'master_ftb', {}, [{ feedbackId: 'master_ftb', options: {}, style: { bgcolor: RED } }])
	p.me2_onoff = simple('ME 2 on / off (orange = on)', 'ME 2\nON/OFF', 'me2_onoff', { mode: 'ME2OnOff' },
		[{ feedbackId: 'me2_on', options: {}, style: { bgcolor: ORANGE, color: BLACK } }])
	p.me2_pgm_name = simple('ME 2 Program (name)', 'ME2 PGM\n$(hongmix:me2_program_name)', 'me2_cut', {},
		[{ feedbackId: 'me2_on', options: {}, style: { bgcolor: ORANGE, color: BLACK } }], 'auto')
	p.me2_pvw_name = simple('ME 2 Preview (name, press = cut)', 'ME2 PVW\n$(hongmix:me2_preview_name)', 'me2_cut', {},
		[{ feedbackId: 'me2_on', options: {}, style: { bgcolor: GREEN } }], 'auto')
	p.me2_ftb_state = simple('ME 2 FTB (state)', 'ME2 FTB', 'me2_ftb', {}, [{ feedbackId: 'me2_ftb', options: {}, style: { bgcolor: RED } }])
	const me2Row3 = ['me2_cut', 'me2_auto', 'me2_ovl1', 'me2_ovl2', 'me2_ovl3', 'me2_ovl4', 'me2_ftb', 'me2_follow']
	const me2Row4 = ['cut_both', 'auto_both', 'master_ftb', 'me2_own', 'me2_onoff', 'me2_pgm_name', 'me2_pvw_name', 'me2_ftb_state']
	S.push({
		id: 'me2',
		name: 'ME 2',
		description: 'ME 2 (Settings › ME 2 in HongMix). Orange = ME 2 Program, green = ME 2 Preview. 32 buttons.',
		definitions: [
			{ id: 'me2_inputs', type: 'simple', name: 'ME 2 Preview (inputs 1–16)', presets: me2Inputs },
			{ id: 'me2_keys', type: 'simple', name: 'ME 2 keys', presets: me2Row3 },
			{ id: 'me2_both', type: 'simple', name: 'Both MEs and Master', presets: me2Row4 },
		],
	})

	// Macro Panel (HongMix 3.0.2+): key 1–32 of page 1 as plain buttons; down and up go through, so holding works too
	const macro = (mode) => ({ actionId: 'macro_press', options: { page: expr('$(local:page)'), key: expr('$(local:key)'), mode } })
	p.macro_key = { ...simple('Macro Panel key', 'MACRO\n$(local:page)/$(local:key)', 'macro_press', {}, [], 'auto', [local('page', 1), local('key', 1)]),
		steps: [{ down: [macro('MacroPanelOn')], up: [macro('MacroPanelOff')] }] }
	S.push({
		id: 'macros',
		name: 'Macro Panel',
		description: 'Each button presses one key of the Macro Panel in HongMix (4 × 4 = key 1–16). For another page change "page" on the button.',
		definitions: [{ id: 'macro_keys_t', type: 'template', name: 'Keys of page 1', presetId: 'macro_key', templateVariableName: 'key',
			templateValues: Array.from({ length: 32 }, (_, i) => ({ name: `Key ${i + 1}`, value: i + 1 })) }],
	})

	addCcuPresets(state, p, S)

	// Replay Delay (HongMix 3.0.2+): a row of 8 per channel, then both channels. LIVE shows the live picture at once,
	// so its key must be held for a second.
	const held = (preset, ms = 1000) => {
		const [step] = preset.steps
		return { ...preset, steps: [{ down: [], up: [], [ms]: { options: { runWhileHeld: true }, actions: step.down } }] }
	}
	const lit = (feedbackId, channel, bgcolor, color = WHITE) => ({ feedbackId, options: { channel }, style: { bgcolor, color } })
	const delayKeys = (channel) => {
		const id = `delay_${channel.toLowerCase()}`, both = channel === 'AB', n = both ? 'A+B' : channel, ch = channel.toLowerCase()
		const v = (k) => `$(hongmix:replay_${ch}_${k})`
		if (!both) {
			p[`${id}_status`] = simple(`Delay ${n}: state and distance from live`, `${n} ${v('status')}\n${v('distance')}`, 'replay_delay_mode', {}, [
				lit('replay_delay_running', channel, GREEN), lit('replay_delay_live', channel, RED),
				lit('replay_delay_building', channel, YELLOW, BLACK), lit('replay_delay_held', channel, YELLOW, BLACK),
			], 'auto')
			p[`${id}_status`].steps = [{ down: [], up: [] }] // shows only
		}
		p[`${id}_on_air`] = simple(`Delay ${n}: goes out on Program or Output 2–4 (red)`, `${n}\nON AIR`, 'replay_delay_mode', {}, [lit('replay_delay_on_air', channel, RED)])
		p[`${id}_on_air`].steps = [{ down: [], up: [] }]
		for (const min of [10, 30, 60]) {
			const t = min === 60 ? '1:00:00' : `${min}:00`
			p[`${id}_set${min}`] = simple(`Delay ${n}: ${min} minutes`, `${n}\n${t}`, 'replay_delay_set', { channel, seconds: t })
		}
		p[`${id}_minus`] = simple(`Delay ${n}: 10 s less`, `${n}\n−10 s`, 'replay_delay_nudge', { channel, seconds: -10 })
		p[`${id}_plus`] = simple(`Delay ${n}: 10 s more`, `${n}\n+10 s`, 'replay_delay_nudge', { channel, seconds: 10 })
		p[`${id}_hold`] = simple(`Delay ${n}: hold / resume (yellow = held)`, `${n}\nHOLD`, 'replay_delay_hold', { channel, hold: '' }, [lit('replay_delay_held', channel, YELLOW, BLACK)])
		p[`${id}_live`] = held(simple(`Delay ${n}: LIVE, hold the key for 1 s (red = at LIVE)`, `${n} LIVE\nhold 1 s`, 'replay_delay_live', { channel }, [lit('replay_delay_live', channel, RED)]))
		p[`${id}_lock`] = simple(`Delay ${n}: lock / unlock (orange = locked)`, `${n}\nLOCK`, 'replay_delay_lock', { channel, lock: 'Toggle' }, [lit('replay_delay_locked', channel, ORANGE, BLACK)])
		p[`${id}_on`] = simple(`Delay ${n}: Delay mode on (orange = on)`, `${n}\nDELAY ON`, 'replay_delay_mode', { channel, mode: 'On' }, [lit('replay_delay_on', channel, ORANGE, BLACK)])
		return [...(both ? [] : ['status']), 'on_air', 'set10', 'minus', 'plus', 'hold', 'live', 'lock', 'on', 'set30', 'set60'].map((k) => `${id}_${k}`)
	}
	p.delay_rec = simple('Replay recording on (Delay plays it; red = recording)', 'REPLAY\nREC', 'api_ReplayStartRecording', {},
		[{ feedbackId: 'replay_recording', options: {}, style: { bgcolor: RED } }])
	S.push({
		id: 'delay',
		name: 'Replay Delay',
		description: 'HongMix 3.0.2+. Green = at the set delay, yellow = building up or held, red = LIVE or on air, orange = locked. Buttons act at once, also on air.',
		definitions: [
			{ id: 'delay_a', type: 'simple', name: 'Channel A', presets: delayKeys('A') },
			{ id: 'delay_b', type: 'simple', name: 'Channel B', presets: delayKeys('B') },
			{ id: 'delay_ab', type: 'simple', name: 'Both channels', presets: [...delayKeys('AB'), 'delay_rec'] },
		],
	})

	// Alerts and Live Captions. The alert keys only show: HongMix has no API to close its notices.
	const alert = (name, text, feedbacks) => ({ ...simple(name, text, '', {}, feedbacks, 'auto'), steps: [{ down: [], up: [] }] })
	p.alert_frames = alert('Frame loss (red = now, orange = lost before)', 'FRAMES LOST\n$(hongmix:frame_loss_total)', [
		{ feedbackId: 'frame_loss', options: { when: 'any' }, style: { bgcolor: ORANGE, color: BLACK } },
		{ feedbackId: 'frame_loss', options: { when: 'losing' }, style: { bgcolor: RED, color: WHITE } },
	])
	p.alert_recording = alert('Recording stopped (red)', 'REC STOPPED\n$(hongmix:recording_stopped)', [
		{ feedbackId: 'recording_stopped', options: { kind: '' }, style: { bgcolor: RED } },
	])
	p.alert_encoder = alert('Encoder load (orange = above 85 %, red = above 100 %)', 'ENCODER\n$(hongmix:encoder_load) %', [
		{ feedbackId: 'encoder_load', options: { percent: 85 }, style: { bgcolor: ORANGE, color: BLACK } },
		{ feedbackId: 'encoder_load', options: { percent: 100 }, style: { bgcolor: RED, color: WHITE } },
	])
	p.alert_error = alert('Why the last button was refused', '$(hongmix:last_error)', [])
	p.captions = simple('Live Captions on / off (green = running)', 'CAPTIONS', 'api_StartStopCaptions', {},
		[{ feedbackId: 'captions', options: {}, style: { bgcolor: GREEN } }])
	p.captions_clear = simple('Clear captions', 'CAPTIONS\nCLEAR', 'api_ClearCaptions', { confirm_on_air: true })
	S.push({
		id: 'alerts',
		name: 'Alerts and Captions',
		description: 'Frames lost, recordings that stopped, encoder load (HongMix 3.0.2+), the last refusal, Live Captions.',
		definitions: ['alert_frames', 'alert_recording', 'alert_encoder', 'alert_error', 'captions', 'captions_clear'],
	})

	// Data sources (HongMix 3.0.0): rows, refresh, freeze; the source name is data source 1 (or edit the button)
	const ds = '$(hongmix:data_1_name)'
	p.data_prev = simple('Data: previous row', `DATA\n◀ ROW`, 'api_DataSourcePreviousRow', { value: ds }, [], '14')
	p.data_next = simple('Data: next row', `DATA\nROW ▶`, 'api_DataSourceNextRow', { value: ds }, [], '14')
	p.data_refresh = simple('Data: refresh now (amber = stale)', 'DATA\nREFRESH', 'api_DataSourceRefresh', { value: ds },
		[{ feedbackId: 'data_stale', options: { source: '' }, style: { bgcolor: ORANGE, color: BLACK } }])
	p.data_freeze = simple('Data: freeze while on air (red = on)', 'DATA\nFREEZE', 'api_DataSourceFreezeOnOff', { value: ds },
		[{ feedbackId: 'data_freeze', options: { source: '' }, style: { bgcolor: RED } }])
	S.push({
		id: 'data',
		name: 'Data',
		description: 'Data source 1 (change the name in the action for another): step rows, refresh, freeze while on air. Amber = stale.',
		definitions: [{ id: 'data_keys', type: 'simple', name: 'Data keys', presets: ['data_prev', 'data_next', 'data_refresh', 'data_freeze'] }],
	})

	return { structure: S, presets: p }
}
