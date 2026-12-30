// Actions: each one is a HongMix API call (GET /api/?Function=…&Input=…&Value=…).
// The hand-made ones below come first; every other documented function is generated from functions.json.
import { generatedActions } from './functions.js'
import { CCU_CONTROLS, ccuCameras, delaySeconds, replayDelay, replayDelays } from './state.js'

export function choices(state) {
	const inputs = (state?.inputs ?? []).map((i) => ({ id: String(i.number), label: `${i.number}. ${i.name}` }))
	const cues = (state?.videoCue?.cues ?? []).map((n, k) => ({ id: String(k + 1), label: `${k + 1}. ${n}` }))
	const mls = (state?.multiLayouts ?? []).map((m) => ({ id: String(m.input), label: `${m.input}. ${m.name}` }))
	const messages = (state?.talent?.messages ?? []).map((t, k) => ({ id: String(k + 1), label: `${k + 1}. ${t}` }))
	const overlays = Array.from({ length: 8 }, (_, k) => ({ id: String(k + 1), label: `Overlay ${k + 1}` }))
	const transitions = Array.from({ length: 4 }, (_, k) => ({ id: String(k + 1), label: `Transition ${k + 1}` }))
	// Aux 1–3 (= Output 2–4): the fixed sources first, then every input by number
	const auxSources = ['Program', 'Preview', 'Clean', 'ME2', 'MultiView'].map((id) => ({ id, label: id })).concat(inputs)
	const auxes = [1, 2, 3].map((k) => ({ id: String(k), label: `Aux ${k} (Output ${k + 1})` }))
	// CCU cameras: 'CAM n · name' by HongMix input number; the option list adds '' = the CCU's selected camera
	const ccuCams = ccuCameras(state).map((x) => ({ id: String(x.input), label: `CAM ${x.cam} · ${x.name}` }))
	// Virtual PTZ inputs (HongMix 3.0.0+); '' = the one selected in HongMix
	const vptz = [{ id: '', label: 'Selected Virtual PTZ' }].concat(
		(state?.virtualPTZ ?? []).map((v) => ({ id: String(v.input), label: `${v.input}. ${v.name}` })))
	return { ccuCams, inputs, cues, mls, messages, overlays, transitions, auxSources, auxes, vptz }
}

const macroDown = new Map() // 'page/key' → when it went down
const macroQueue = new Map() // 'page/key' → its last call

/** One Macro Panel key. Its down and up go out one after the other, and up says how long the button was down: a slow
 *  network can't turn a short press into a hold (which stops a recording). A press that had to wait for more than a second
 *  is dropped: it must not run long after the finger. Letting go is always sent, and once more when it did not arrive. */
function macroPress(send, mode, value) {
	const at = Date.now()
	const extra = { value }
	if (mode === 'MacroPanelOn') macroDown.set(value, at)
	if (mode === 'MacroPanelOff' && macroDown.has(value)) {
		extra.duration = String(at - macroDown.get(value))
		macroDown.delete(value)
	}
	const run = (macroQueue.get(value) ?? Promise.resolve()).catch(() => {}).then(() => {
		if (mode !== 'MacroPanelOff' && Date.now() - at > 1000) return undefined
		return send(mode, extra)
	}).then((ok) => (ok === false && mode === 'MacroPanelOff' ? send(mode, extra, { keepError: true }) : ok)) // a lost "let go" may leave a camera moving: once more
	macroQueue.set(value, run)
	const done = () => { if (macroQueue.get(value) === run) macroQueue.delete(value) }
	run.then(done, done)
	return run
}

const input = (c) => ({
	type: 'dropdown',
	id: 'input',
	label: 'Input',
	choices: c.inputs,
	default: c.inputs[0]?.id ?? '1',
	allowCustom: true, // a number or a name, also for inputs added later
})

/** Camera option of the CCU actions and feedbacks: '' = the camera the CCU has selected. */
export const ccuCameraOption = (c) => ({
	type: 'dropdown',
	id: 'camera',
	label: 'Camera',
	choices: [{ id: '', label: 'Selected camera' }, ...c.ccuCams],
	default: '',
	allowCustom: true, // a HongMix input number
})
export const ccuControlOption = (onlyNumbers = false) => {
	const list = CCU_CONTROLS.filter((x) => !(onlyNumbers && x.onoff))
	return { type: 'dropdown', id: 'control', label: 'Control', choices: list.map(({ id, label }) => ({ id, label })), default: list[0].id }
}
const ccuMode = {
	type: 'dropdown', id: 'mode', label: 'Do', default: 'toggle',
	choices: [{ id: 'toggle', label: 'Toggle' }, { id: 'on', label: 'On' }, { id: 'off', label: 'Off' }],
}
export const REPLAY_CHANNELS = [{ id: 'A', label: 'A' }, { id: 'B', label: 'B' }, { id: 'AB', label: 'A + B' }]
export const VPTZ_FACES = ['A', 'B', 'C', 'D'].map((f) => ({ id: f, label: `Person ${f}` }))
export const VPTZ_MOVES = [
	['left', 'Pan left'], ['right', 'Pan right'], ['up', 'Tilt up'], ['down', 'Tilt down'], ['in', 'Zoom in'], ['out', 'Zoom out'],
]
/** Direction → [function, sign of the step]. */
export function vptzMove(dir) {
	return {
		left: ['VirtualPTZPan', -1], right: ['VirtualPTZPan', 1], up: ['VirtualPTZTilt', -1], down: ['VirtualPTZTilt', 1],
		in: ['VirtualPTZZoom', 1], out: ['VirtualPTZZoom', -1],
	}[dir] ?? ['VirtualPTZPan', 1]
}
/**
 * The function for ME 2's Auto: its own effect by name (`me2.effect` in the state). HongMix has no "ME 2 Auto", and
 * QuickPlay needs an Input: ME 2's Preview as the module last heard it, which may be the one before. An effect
 * without Input takes the Preview HongMix has now, with ME 2's own duration. Not known: Fade. Only names from this
 * list ("FadeToBlack" would black ME 2 out).
 */
const ME2_EFFECTS = ['Fade', 'Merge', 'Wipe', 'Slide', 'Fly', 'CrossZoom', 'Zoom']
export const me2AutoFunction = (state) => ME2_EFFECTS.find((e) => e === state?.me2?.effect) ?? 'Fade'
/** No input = HongMix uses the selected Virtual PTZ. */
const withInput = (input, p = {}) => (input ? { input, ...p } : p)
const vptzInput = (c, allowSelected = true) => ({
	type: 'dropdown',
	id: 'input',
	label: 'Virtual PTZ input',
	choices: allowSelected ? c.vptz : c.vptz.slice(1),
	default: allowSelected ? '' : (c.vptz[1]?.id ?? '1'),
	allowCustom: true,
})

/** `send(fn, { input, value, player })` calls the API; `call(fn, params)` is the same for generated actions.
 *  `getState()`: the state when a button is pressed (`state` is the one the definitions were made with). */
export function actionDefinitions(state, send, call, log, getState = () => state, hold = null) {
	const c = choices(state)
	const simple = (name, fn, value) => ({ name, options: [], callback: () => send(fn, value ? { value } : {}) })
	// Video Cue: which player (1 = the first; buttons made before players existed play player 1)
	const cuePlayer = { type: 'number', id: 'player', label: 'Video Cue player', default: 1, min: 1, max: 8 }
	const cue = (name, fn) => ({ name, options: [cuePlayer], callback: (a) => send(fn, { player: a.options.player || 1 }) })
	const rch = { type: 'dropdown', id: 'channel', label: 'Channel', choices: REPLAY_CHANNELS, default: 'A' }
	const vars = async (v, context) => {
		let s = String(v ?? '')
		if (s.includes('$(') && context?.parseVariablesInString) s = await context.parseVariablesInString(s)
		return s.trim()
	}
	// Replay Delay: 'AB' = the channels in Delay mode (none known yet: both, and HongMix says why not)
	const delayChannels = (ch) => {
		if (ch !== 'AB') return [ch]
		const on = replayDelays(getState(), 'AB').map((d) => d.channel)
		return on.length ? on : ['A', 'B']
	}
	const eachDelay = async (channels, fn, value) => {
		for (const [k, Channel] of channels.entries()) await send(fn, value ? { Channel, value } : { Channel }, { keepError: k > 0 })
	}
	/** One channel: HongMix toggles. Both: one direction for both, so they can't end up opposite. */
	const toggled = (channels, value, isOn) => {
		if (channels.length < 2 || (value && value !== 'Toggle')) return value
		return channels.every((ch) => isOn(replayDelay(getState(), ch) ?? {})) ? 'Off' : 'On'
	}
	const delayTime = (label) => ({ type: 'textinput', id: 'seconds', label, default: '600', useVariables: true })
	const readDelay = async (text, context) => {
		const t = await vars(text, context)
		const s = delaySeconds(t)
		if (s === null) log?.('warn', `Delay not sent: "${t}" is not a time (600, 10:00 or 1:30:00)`)
		return s
	}
	const ccuCam = ccuCameraOption(c)
	const ccuPush = (name, fn) => ({ name, options: [ccuCam], callback: (a) => send(fn, { input: a.options.camera }) })
	const ccuToggle = (name, fn) => ({
		name,
		options: [ccuCam, ccuMode],
		callback: (a) => send(fn, { input: a.options.camera, value: a.options.mode }),
	})
	const intercomNumber = { type: 'textinput', id: 'number', label: 'Number, role, all or directors', default: '1' }
	const pauseMode = { type: 'dropdown', id: 'mode', label: 'Do', default: 'PauseResume',
		choices: [{ id: 'PauseResume', label: 'Pause / resume' }, { id: 'Pause', label: 'Pause' }, { id: 'Resume', label: 'Resume' }] }
	const made = {
		cut: simple('Cut (Preview → Program)', 'Cut'),
		transition: {
			name: 'Transition (AUTO with transition 1–4)',
			options: [{ type: 'dropdown', id: 'n', label: 'Transition', choices: c.transitions, default: '1' }],
			callback: (a) => send(`Transition${a.options.n}`),
		},
		ftb: simple('Fade to black (toggle)', 'FadeToBlack'),
		stinger: simple('Stinger', 'Stinger1'),
		preview_input: {
			name: 'Input to Preview',
			options: [input(c)],
			callback: (a) => send('PreviewInput', { input: a.options.input }),
		},
		program_input: {
			name: 'Input straight to Program (cut)',
			options: [input(c)],
			callback: (a) => send('CutDirect', { input: a.options.input }),
		},
		quick_play: {
			name: 'Quick Play (input to Program with transition 1)',
			options: [input(c)],
			callback: (a) => send('QuickPlay', { input: a.options.input }),
		},
		overlay: {
			name: 'Overlay on / off (input on an overlay channel)',
			options: [{ type: 'dropdown', id: 'channel', label: 'Channel', choices: c.overlays, default: '1' }, input(c)],
			callback: (a) => send(`OverlayInput${a.options.channel}`, { input: a.options.input }),
		},
		overlays_off: simple('All overlays off', 'OverlayInputAllOff'),
		ptz_track: {
			name: 'PTZ: track a person (start / stop / toggle)',
			options: [
				input(c),
				{ type: 'dropdown', id: 'mode', label: 'Do', default: 'Toggle',
					choices: [{ id: 'Toggle', label: 'Toggle' }, { id: 'Start', label: 'Start' }, { id: 'Stop', label: 'Stop' }] },
				{ type: 'dropdown', id: 'shot', label: 'Shot', default: '',
					choices: [{ id: '', label: 'As set in HongMix' }, { id: 'Close', label: 'Close' },
						{ id: 'Waist', label: 'Waist' }, { id: 'Full', label: 'Full' }] },
				{ type: 'dropdown', id: 'zoom', label: 'Zoom along (closer / further away)', default: '',
					choices: [{ id: '', label: 'As set in HongMix' }, { id: 'On', label: 'On' }, { id: 'Off', label: 'Off' }] },
			],
			callback: async (a) => {
				const o = a.options
				if (o.mode !== 'Stop' && o.zoom) await send('PTZTrackZoom', { input: o.input, value: o.zoom })
				// 'None' from before the zoom switch: zoom off
				const shot = o.shot === 'None' ? '' : o.shot
				if (o.shot === 'None' && o.mode !== 'Stop') await send('PTZTrackZoom', { input: o.input, value: 'Off' })
				await send(`PTZTrack${o.mode}`, o.mode !== 'Stop' && shot ? { input: o.input, value: shot } : { input: o.input })
			},
		},
		ptz_track_lock: {
			name: 'PTZ: tracking pan lock / tilt lock',
			options: [
				input(c),
				{ type: 'dropdown', id: 'axis', label: 'Lock', default: 'Tilt',
					choices: [{ id: 'Pan', label: 'Pan lock (only tilts)' }, { id: 'Tilt', label: 'Tilt lock (only pans)' }] },
				{ type: 'dropdown', id: 'value', label: 'Do', default: 'Toggle',
					choices: [{ id: 'Toggle', label: 'Toggle' }, { id: 'On', label: 'On' }, { id: 'Off', label: 'Off' }] },
			],
			callback: (a) => send(`PTZTrack${a.options.axis}Lock`, { input: a.options.input, value: a.options.value }),
		},
		mute: {
			name: 'Audio on / off (input)',
			options: [input(c)],
			callback: (a) => send('Audio', { input: a.options.input }),
		},
		play_pause: {
			name: 'Play / pause (media input)',
			options: [input(c)],
			callback: (a) => send('PlayPause', { input: a.options.input }),
		},
		recording: simple('Recording start / stop', 'StartStopRecording'),
		streaming: simple('Streaming start / stop', 'StartStopStreaming'),
		// Video Cue
		aux_source: {
			name: 'Aux: set source (Output 2–4; every monitor on that aux follows)',
			options: [
				{ type: 'dropdown', id: 'aux', label: 'Aux', choices: c.auxes, default: '1' },
				{ type: 'dropdown', id: 'source', label: 'Source', choices: c.auxSources, default: 'Program', allowCustom: true },
			],
			callback: (a) => {
				const { aux, source } = a.options
				const fn = `SetOutput${Number(aux) + 1}`
				return /^\d+$/.test(String(source)) ? send(fn, { input: source, value: 'Input' }) : send(fn, { value: source })
			},
		},
		replay_to_vc: {
			name: 'Replay: clip to Video Cue (playlist "Replays")',
			options: [{ type: 'textinput', id: 'clip', label: 'Clip number (empty = last clip)', default: '' }],
			callback: (a) => send('ReplayToVideoCue', a.options.clip ? { value: a.options.clip } : {}),
		},
		// Replay Delay (HongMix 3.0.2): channel A, B or both. Each channel gets its own call, so each refusal is in the log.
		replay_delay_mode: {
			name: 'Replay: mode (Replay / Delay)',
			options: [rch, { type: 'dropdown', id: 'mode', label: 'Mode', choices: [{ id: 'On', label: 'Delay' }, { id: 'Off', label: 'Replay' }, { id: 'Toggle', label: 'Toggle' }], default: 'On' }],
			callback: (a) => {
				const chs = a.options.channel === 'AB' ? ['A', 'B'] : [a.options.channel]
				return eachDelay(chs, 'ReplayDelayMode', toggled(chs, a.options.mode, (d) => d.mode === 'delay'))
			},
		},
		replay_delay_set: {
			name: 'Replay: Delay — set delay (never more than the buffer keeps)',
			options: [rch, delayTime('Delay (seconds, m:ss or h:mm:ss; 0 = LIVE)')],
			callback: async (a, context) => {
				const s = await readDelay(a.options.seconds, context)
				if (s !== null) return eachDelay(delayChannels(a.options.channel), 'ReplayDelaySet', String(s))
			},
		},
		replay_delay_live: {
			name: 'Replay: Delay — LIVE (no delay; at once, also on air)',
			options: [rch],
			callback: (a) => eachDelay(delayChannels(a.options.channel), 'ReplayDelayLive'),
		},
		replay_delay_hold: {
			name: 'Replay: Delay — Hold (the delay grows) / resume',
			options: [rch, { type: 'dropdown', id: 'hold', label: 'Hold', choices: [{ id: '', label: 'Toggle' }, { id: 'On', label: 'Hold' }, { id: 'Off', label: 'Resume' }], default: '' }],
			callback: (a) => {
				const chs = delayChannels(a.options.channel)
				return eachDelay(chs, 'ReplayDelayHold', toggled(chs, a.options.hold, (d) => d.held))
			},
		},
		replay_delay_nudge: {
			name: 'Replay: Delay — nudge (−10 s / +10 s)',
			options: [rch, { type: 'number', id: 'seconds', label: 'Seconds (+ = more delay)', default: 10, min: -3600, max: 3600 }],
			callback: (a) => eachDelay(delayChannels(a.options.channel), 'ReplayDelayNudge', String(a.options.seconds)),
		},
		replay_delay_lock: {
			name: 'Replay: Delay — lock',
			options: [rch, { type: 'dropdown', id: 'lock', label: 'Lock', choices: [{ id: 'Toggle', label: 'Toggle' }, { id: 'On', label: 'Lock' }, { id: 'Off', label: 'Unlock' }], default: 'Toggle' }],
			callback: (a) => {
				const chs = delayChannels(a.options.channel)
				return eachDelay(chs, 'ReplayDelayLock', toggled(chs, a.options.lock, (d) => d.locked))
			},
		},
		replay_delay_both: {
			name: 'Replay: Delay — same delay on both channels',
			options: [delayTime('Delay (seconds, m:ss or h:mm:ss)')],
			callback: async (a, context) => {
				const s = await readDelay(a.options.seconds, context)
				if (s === null) return
				// HongMix answers OK when only one channel took it: say which one did not
				for (const d of replayDelays(getState(), 'AB')) if (d.locked) log?.('warn', `ReplayDelayBoth: Channel ${d.channel} is locked`)
				return send('ReplayDelayBoth', { value: String(s) })
			},
		},
		replay_delay_sound_only: {
			name: "Replay: Delay — Program sends only the Delay's sound while it shows one",
			options: [{ type: 'dropdown', id: 'on', label: "Delay's sound only", choices: [{ id: 'Toggle', label: 'Toggle' }, { id: 'On', label: 'On' }, { id: 'Off', label: 'Off' }], default: 'Toggle' }],
			callback: (a) => send('ReplayDelaySoundOnly', { value: a.options.on }),
		},
		// Phone intercom (HongMix 3.0.7+). By number: a person who is renamed keeps their button.
		intercom_hold: {
			name: 'Intercom: hold to talk, button down',
			options: [intercomNumber],
			callback: (a) => hold?.press(a.options.number),
		},
		intercom_release: {
			name: 'Intercom: hold to talk, button up',
			options: [intercomNumber],
			callback: (a) => hold?.release(a.options.number),
		},
		intercom_listen: {
			name: 'Intercom: listen to a number',
			options: [intercomNumber, { type: 'dropdown', id: 'mode', label: 'Listen', default: 'toggle', choices: ['toggle', 'on', 'off'].map((id) => ({ id, label: id })) }],
			callback: (a) => send('IntercomListen', { value: `${a.options.number};${a.options.mode}` }),
		},
		intercom_volume_step: {
			name: 'Intercom: volume of a number up / down',
			options: [intercomNumber, { type: 'number', id: 'step', label: 'Change (- = quieter)', default: 5, min: -100, max: 100 }],
			callback: (a) => send('IntercomVolume', { value: `${a.options.number};${a.options.step < 0 ? '' : '+'}${a.options.step}` }),
		},
		// Recording pause (HongMix 3.0.7+): the pause is not in the file
		recording_pause: {
			name: 'Recording: pause / resume (all)',
			options: [pauseMode],
			callback: (a) => send(`${a.options.mode}Recording`),
		},
		multicorder_pause: {
			name: 'MultiCorder: pause / resume (all, or the recording of one input)',
			options: [pauseMode, { type: 'textinput', id: 'input', label: 'Input (empty = all)', default: '' }],
			callback: (a) => send(`${a.options.mode}MultiCorder`, { input: a.options.input }),
		},
		vc_go: cue('Video Cue: GO (next cue)', 'VideoCueGo'),
		vc_stop: cue('Video Cue: STOP (fade out)', 'VideoCueStop'),
		vc_next: cue('Video Cue: select next cue', 'VideoCueNext'),
		vc_previous: cue('Video Cue: select previous cue', 'VideoCuePrevious'),
		vc_panic: cue('Video Cue: PANIC (black, silent)', 'VideoCuePanic'),
		vc_select: {
			name: 'Video Cue: select cue',
			options: [{ type: 'dropdown', id: 'cue', label: 'Cue (names: player 1; a number works for any player)', choices: c.cues, default: c.cues[0]?.id ?? '1', allowCustom: true }, cuePlayer],
			callback: (a) => send('VideoCueSelect', { value: a.options.cue, player: a.options.player || 1 }),
		},
		// MultiLayouts
		ml_scene: {
			name: 'MultiLayout: take scene',
			options: [
				{ type: 'dropdown', id: 'input', label: 'MultiLayout input', choices: c.mls, default: c.mls[0]?.id ?? '1', allowCustom: true },
				{ type: 'textinput', id: 'scene', label: 'Scene (number or name)', default: '1' },
			],
			callback: (a) => send('MultiLayoutScene', { input: a.options.input, value: a.options.scene }),
		},
		ml_next: {
			name: 'MultiLayout: next scene',
			options: [{ type: 'dropdown', id: 'input', label: 'MultiLayout input', choices: c.mls, default: c.mls[0]?.id ?? '1', allowCustom: true }],
			callback: (a) => send('MultiLayoutNext', { input: a.options.input }),
		},
		// Talent Cue
		talent_start_pause: simple('Talent Cue: timer start / pause', 'TalentStartPause'),
		talent_reset: simple('Talent Cue: timer reset', 'TalentReset'),
		talent_add: {
			name: 'Talent Cue: add / remove time',
			options: [{ type: 'number', id: 'seconds', label: 'Seconds (negative = less)', default: 60, min: -3600, max: 3600 }],
			callback: (a) => send('TalentAddTime', { value: String(a.options.seconds) }),
		},
		talent_message: {
			name: 'Talent Cue: show message (0 = hide)',
			options: [{ type: 'dropdown', id: 'message', label: 'Message', choices: [{ id: '0', label: 'Hide' }, ...c.messages], default: '1', allowCustom: true }],
			callback: (a) => send('TalentMessage', { value: a.options.message }),
		},
		talent_blackout: simple('Talent Cue: blackout on / off', 'TalentBlackout'),
		// Changes direct live / On take
		changes_mode: simple('Changes: Direct live ↔ On take', 'ChangesLiveOnOff'),
		changes_apply: simple('Changes: apply waiting changes (no switch)', 'ApplyChanges'),
		// ME 2 (HongMix 2.9.6+, Settings › ME 2). While ME 2 is off HongMix ignores these and answers "ME 2 off".
		me2_preview_input: {
			name: 'ME 2: input to Preview',
			options: [input(c)],
			callback: (a) => send('PreviewInput', { input: a.options.input, Mix: 1 }),
		},
		me2_program_input: {
			name: 'ME 2: input straight to Program (cut)',
			options: [input(c)],
			callback: (a) => send('CutDirect', { input: a.options.input, Mix: 1 }),
		},
		me2_cut: { name: 'ME 2: Cut', options: [], callback: () => send('Cut', { Mix: 1 }) },
		me2_auto: { name: 'ME 2: Auto (its own transition)', options: [], callback: () => send(me2AutoFunction(getState()), { Mix: 1 }) },
		me2_overlay: {
			name: 'ME 2: overlay on / off (1–4)',
			options: [{ type: 'dropdown', id: 'channel', label: 'Channel', choices: c.overlays.slice(0, 4), default: '1' }, {
				...input(c), label: 'Input (empty = the overlay\'s own input)', default: '' }],
			// no input: the channel's last input (on / off)
			callback: (a) => a.options.input
				? send(`OverlayInput${a.options.channel}`, { input: a.options.input, Mix: 1 })
				: send(`OverlayInput${a.options.channel}Last`, { Mix: 1 }),
		},
		me2_ftb: { name: 'ME 2: fade to black (toggle)', options: [], callback: () => send('FadeToBlack', { Mix: 1 }) },
		cut_both: simple('ME 1 + ME 2: Cut both', 'CutBoth'),
		auto_both: simple('ME 1 + ME 2: Auto both', 'AutoBoth'),
		me2_follow: {
			name: 'ME 2: follow ME 1 / own switching',
			options: [{ type: 'dropdown', id: 'mode', label: 'ME 2', default: 'ME2Follow',
				choices: [{ id: 'ME2Follow', label: 'Follow ME 1' }, { id: 'ME2Own', label: 'Own switching' }] }],
			callback: (a) => send(a.options.mode),
		},
		master_ftb: simple('Master: fade to black (both MEs, toggle)', 'MasterFadeToBlack'),
		// Virtual PTZ (HongMix 3.0.0+): Input empty = the Virtual PTZ selected in HongMix
		// The Macro Panel stands on its own: a button here only presses key N there
		macro_press: {
			name: 'Macro Panel: press a key',
			options: [
				{ type: 'number', id: 'page', label: 'Page (1 = the first)', default: 1, min: 1, max: 50 },
				{ type: 'number', id: 'key', label: 'Key (left to right, top to bottom)', default: 1, min: 1, max: 160 },
				{ type: 'dropdown', id: 'mode', label: 'As', default: 'MacroPress', choices: [
					{ id: 'MacroPress', label: 'Press and let go' }, { id: 'MacroPanelOn', label: 'Down (use Up on release)' },
					{ id: 'MacroPanelOff', label: 'Up' }, { id: 'MacroHold', label: 'Hold steps' }] },
			],
			callback: (a) => macroPress(send, a.options.mode || 'MacroPress', `${a.options.page}/${a.options.key}`),
		},
		vptz_select: {
			name: 'Virtual PTZ: select (joystick / buttons without an input work on it)',
			options: [vptzInput(c, false)],
			callback: (a) => send('VirtualPTZSelect', { input: a.options.input }),
		},
		vptz_move: {
			name: 'Virtual PTZ: pan / tilt / zoom step',
			options: [
				vptzInput(c),
				{ type: 'dropdown', id: 'dir', label: 'Move', default: 'right', choices: VPTZ_MOVES.map(([id, label]) => ({ id, label })) },
				{ type: 'number', id: 'step', label: 'Step (share of the box, 0.01–1)', default: 0.1, min: 0.01, max: 1, step: 0.01 },
			],
			callback: (a) => {
				const [fn, sign] = vptzMove(a.options.dir)
				return send(fn, withInput(a.options.input, { value: String(sign * (Number(a.options.step) || 0.1)) }))
			},
		},
		vptz_preset: {
			name: 'Virtual PTZ: recall / save preset',
			options: [
				vptzInput(c),
				{ type: 'dropdown', id: 'mode', label: 'Do', default: 'Recall',
					choices: [{ id: 'Recall', label: 'Recall' }, { id: 'Save', label: 'Save the current framing' }] },
				{ type: 'number', id: 'preset', label: 'Preset', default: 1, min: 1, max: 99 },
			],
			callback: (a) => send(`VirtualPTZ${a.options.mode}Preset`, withInput(a.options.input, { value: String(a.options.preset) })),
		},
		vptz_follow: {
			name: 'Virtual PTZ: auto-follow on / off / toggle',
			options: [
				vptzInput(c),
				{ type: 'dropdown', id: 'mode', label: 'Do', default: 'OnOff',
					choices: [{ id: 'OnOff', label: 'Toggle' }, { id: 'On', label: 'On' }, { id: 'Off', label: 'Off' }] },
			],
			callback: (a) => send(`VirtualPTZFollow${a.options.mode}`, withInput(a.options.input)),
		},
		vptz_follow_face: {
			name: 'Virtual PTZ: follow person A–D',
			options: [vptzInput(c), { type: 'dropdown', id: 'face', label: 'Person', default: 'A', choices: VPTZ_FACES }],
			callback: (a) => send('VirtualPTZFollowFace', withInput(a.options.input, { value: a.options.face })),
		},
		vptz_speed: {
			name: 'Virtual PTZ: follow speed',
			options: [vptzInput(c), { type: 'number', id: 'speed', label: 'Speed (0 = smooth, 1 = fast)', default: 0.4, min: 0, max: 1, step: 0.05 }],
			callback: (a) => send('VirtualPTZSpeed', withInput(a.options.input, { value: String(a.options.speed) })),
		},
		me2_onoff: {
			name: 'ME 2: on / off',
			options: [{ type: 'dropdown', id: 'mode', label: 'Do', default: 'ME2OnOff',
				choices: [{ id: 'ME2OnOff', label: 'Toggle' }, { id: 'ME2On', label: 'On' }, { id: 'ME2Off', label: 'Off' }] }],
			// off is refused while an output, a stream or a recording shows ME 2 (HongMix answers "ME 2 in use")
			callback: (a) => send(a.options.mode),
		},
		// CCU (HongMix 2.9.6+): camera '' = the camera selected in HongMix's CCU panel (no Input sent)
		ccu_select: {
			name: 'CCU: select camera',
			options: [{
				type: 'dropdown', id: 'camera', label: 'Camera (CAM key)', choices: c.ccuCams,
				default: c.ccuCams[0]?.id ?? '1', allowCustom: true,
			}],
			callback: (a) => send('CCUSelect', { input: a.options.camera }),
		},
		ccu_set: {
			name: 'CCU: set a control to a number (iris 2.8, gain 6, shutter 50, wb 5600 …)',
			options: [
				ccuControlOption(true),
				{ type: 'textinput', id: 'value', label: 'Number as the panel shows it (F2.8 → 2.8, +6 dB → 6, 1/50 → 50)', default: '0', useVariables: true },
				ccuCam,
			],
			callback: async (a, context) => {
				let v = String(a.options.value ?? '')
				if (v.includes('$(') && context?.parseVariablesInString) v = await context.parseVariablesInString(v)
				return send('CCUSet', { input: a.options.camera, value: `${a.options.control},${v.trim()}` })
			},
		},
		ccu_step: {
			name: 'CCU: step a control up / down',
			options: [
				ccuControlOption(true),
				{ type: 'dropdown', id: 'dir', label: 'Direction', default: 'up', choices: [{ id: 'up', label: 'Up' }, { id: 'down', label: 'Down' }] },
				{ type: 'number', id: 'steps', label: 'Steps', default: 1, min: 1, max: 10 },
				ccuCam,
			],
			callback: (a) => {
				const n = Math.min(10, Math.max(1, Math.round(Number(a.options.steps)) || 1))
				return send('CCUStep', { input: a.options.camera, value: `${a.options.control},${a.options.dir === 'down' ? 'down' : 'up'}${n > 1 ? `,${n}` : ''}` })
			},
		},
		ccu_awb: ccuPush('CCU: auto white balance (one push)', 'CCUAWB'),
		ccu_abb: ccuPush('CCU: auto black balance', 'CCUABB'),
		ccu_af: ccuPush('CCU: autofocus (one push)', 'CCUAF'),
		ccu_call: ccuPush('CCU: CALL (the CAM key blinks)', 'CCUCall'),
		ccu_bars: ccuToggle('CCU: colour bars on / off', 'CCUBars'),
		ccu_detail: ccuToggle('CCU: detail on / off', 'CCUDetail'),
		ccu_knee: ccuToggle('CCU: knee on / off', 'CCUKnee'),
		ccu_auto_iris: ccuToggle('CCU: auto iris on / off', 'CCUAutoIris'),
		ccu_panel_active: {
			name: 'CCU: panel ACTIVE / locked',
			options: [ccuMode],
			callback: (a) => send('CCUPanelActive', { value: a.options.mode }),
		},
		ccu_coarse: {
			name: 'CCU: COARSE (4 steps at a time) on / off',
			options: [ccuMode],
			callback: (a) => send('CCUCoarse', { value: a.options.mode }),
		},
		ccu_scene: {
			name: 'CCU: recall / store scene 1–6',
			options: [
				{ type: 'dropdown', id: 'mode', label: 'Do', default: 'recall', choices: [{ id: 'recall', label: 'Recall' }, { id: 'store', label: 'Store' }] },
				{ type: 'number', id: 'scene', label: 'Scene', default: 1, min: 1, max: 6 },
				ccuCam,
			],
			callback: (a) => {
				const n = Math.min(6, Math.max(1, Math.round(Number(a.options.scene)) || 1))
				return send('CCUScene', { input: a.options.camera, value: `${a.options.mode === 'store' ? 'store' : 'recall'},${n}` })
			},
		},
		// anything else from the API
		function: {
			name: 'Any API function',
			options: [
				{ type: 'textinput', id: 'fn', label: 'Function', default: 'Cut' },
				{ type: 'textinput', id: 'input', label: 'Input (optional)', default: '' },
				{ type: 'textinput', id: 'value', label: 'Value (optional)', default: '' },
			],
			callback: (a) => send(a.options.fn, { input: a.options.input, value: a.options.value }),
		},
	}
	return call ? { ...made, ...generatedActions(c.inputs, call, log) } : made
}
