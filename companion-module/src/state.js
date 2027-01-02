// Pure helpers: HongMix's /companion.json → Companion variables and feedback answers.
// No Companion API here, so test/state.test.js can check it without Companion running.

/** "1:05", "-0:12" (overtime), "" for a negative "unknown" (-1 from HongMix means: nothing on air). */
export function clock(seconds, { unknownBelowZero = false } = {}) {
	if (typeof seconds !== 'number' || Number.isNaN(seconds)) return ''
	if (unknownBelowZero && seconds < 0) return ''
	const s = Math.floor(Math.abs(seconds))
	return `${seconds < 0 ? '-' : ''}${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`
}

/** Video Cue player `p` (1, 2, …; empty = 1). Player 1 is `videoCue` (also from HongMix without players);
 *  another player only when HongMix lists it, else null. */
export function cuePlayer(state, p) {
	const n = Number(p) || 1
	if (n === 1) return state?.videoCue ?? {}
	return state?.videoCuePlayers?.find((x) => x.player === n) ?? null
}

/** "1:05:09" / "10:00" from seconds (Replay Delay). */
export function hms(seconds) {
	if (typeof seconds !== 'number' || Number.isNaN(seconds) || seconds < 0) return ''
	const s = Math.floor(seconds)
	const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60
	return h > 0 ? `${h}:${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}` : `${m}:${String(r).padStart(2, '0')}`
}

/** Replay Delay channel 'A' / 'B' (HongMix 3.0.2), else null. */
export function replayDelay(state, channel) {
	const c = String(channel ?? 'A').toUpperCase()
	return (state?.replayDelay ?? []).find((d) => d.channel === c) ?? null
}

/** The channels an 'A' / 'B' / 'AB' option means: for AB those in Delay mode. */
export function replayDelays(state, channel) {
	if (String(channel ?? 'A').toUpperCase() !== 'AB') return [replayDelay(state, channel)].filter(Boolean)
	return (state?.replayDelay ?? []).filter((d) => d.mode === 'delay')
}

/** Seconds from "600", "10:00" or "1:30:00"; null when it is none of these. */
export function delaySeconds(text) {
	const s = String(text ?? '').trim()
	if (/^\d+(\.\d+)?$/.test(s)) return Number(s)
	const m = s.match(/^(?:(\d+):)?(\d+):([0-5]\d)$/)
	if (!m || (m[1] !== undefined && Number(m[2]) > 59)) return null
	return Number(m[1] ?? 0) * 3600 + Number(m[2]) * 60 + Number(m[3])
}

/** One word for a key: what the channel does now. */
export function delayStatus(d) {
	if (!d) return ''
	if (d.mode !== 'delay') return 'REPLAY'
	if (d.held) return 'HOLD'
	if (d.building) return 'BUILDING'
	return Number(d.delay) === 0 ? 'LIVE' : 'DELAY'
}

const WHY = { disk: 'disk gone', space: 'disk full', write: 'write error' }
const STOP_KINDS = { recording: 'Recording', multiCorder: 'MultiCorder', replay: 'Replay' }

/**
 * Recordings that should run and don't write: [{ kind, name, why }]. From HongMix 3.0.2's notice (`alerts`, read every
 * few seconds) and, at once and also with older HongMix, from a record output that reports an error.
 */
export function stoppedRecordings(state, kind = '') {
	const list = (state?.alerts?.stops ?? []).map((s) => ({ kind: s.kind, name: s.name, why: WHY[s.why] ?? '' }))
	for (const o of state?.outputs ?? []) {
		if (o.kind === 'record' && o.error && !list.some((s) => s.kind === 'recording' && s.name === o.name)) {
			list.push({ kind: 'recording', name: o.name ?? '', why: '' })
		}
	}
	// the notice was closed in HongMix, but still no recording writes
	if (state?.alerts?.recordingDead && !list.some((s) => s.kind === 'recording')) list.push({ kind: 'recording', name: '', why: '' })
	return kind ? list.filter((s) => s.kind === kind) : list
}

/** Players 2, 3, … as HongMix lists them. */
const morePlayers = (state) => (state?.videoCuePlayers ?? []).filter((x) => x.player > 1)

export function inputName(state, number) {
	return state?.inputs?.find((i) => i.number === number)?.name ?? ''
}

/** Data sources (3.0.0) that have not read well lately (stale or failed); `name` empty = any, else that source only. */
export function staleSources(state, name = '') {
	const want = String(name ?? '').trim().toLowerCase()
	return (state?.dataSources ?? []).filter((d) => d.stale && (!want || String(d.name).toLowerCase() === want))
}

/** Variable definitions (SDK 2: an object by id): fixed ones, one name per input, one per MultiLayout. */
export function variableDefinitions(state) {
	const defs = {
		program_number: { name: 'Program input number' },
		program_name: { name: 'Program input name' },
		preview_number: { name: 'Preview input number' },
		preview_name: { name: 'Preview input name' },
		recording: { name: 'Recording (true/false)' },
		streaming: { name: 'Streaming (true/false)' },
		vc_live_name: { name: 'Video Cue: cue on air' },
		vc_next_name: { name: 'Video Cue: next cue (GO starts it)' },
		vc_next_number: { name: 'Video Cue: next cue number' },
		vc_remaining: { name: 'Video Cue: time left of the cue on air (m:ss)' },
		vc_progress: { name: 'Video Cue: how far the cue on air is (0–100, for a gauge)' },
		talent_time: { name: 'Talent Cue: timer (m:ss, - in overtime)' },
		talent_phase: { name: 'Talent Cue: normal / warning / critical / overtime' },
		talent_progress: { name: 'Talent Cue: time used (0–100, for a gauge)' },
		talent_message: { name: 'Talent Cue: message on the display' },
		held_changes: { name: 'Inputs whose changes wait for a take (On take)' },
		me2_on: { name: 'ME 2 on (true/false)' },
		me2_program: { name: 'ME 2 Program input number (0 = none or ME 2 off)' },
		me2_program_name: { name: 'ME 2 Program input name' },
		me2_preview: { name: 'ME 2 Preview input number (0 = none or ME 2 off)' },
		me2_preview_name: { name: 'ME 2 Preview input name' },
		data_stale: { name: 'Data: some data source is stale or failed (true/false)' },
		data_stale_count: { name: 'Data: number of stale data sources' },
	}
	for (const ch of ['a', 'b']) {    // Replay Delay (HongMix 3.0.2)
		const C = ch.toUpperCase()
		defs[`replay_${ch}_mode`] = { name: `Replay ${C}: mode (replay / delay)` }
		defs[`replay_${ch}_delay`] = { name: `Replay ${C}: Delay applied (h:mm:ss)` }
		defs[`replay_${ch}_distance`] = { name: `Replay ${C}: distance from live (h:mm:ss)` }
		defs[`replay_${ch}_delay_seconds`] = { name: `Replay ${C}: Delay applied (seconds, for expressions)` }
		defs[`replay_${ch}_distance_seconds`] = { name: `Replay ${C}: distance from live (seconds, for expressions)` }
		defs[`replay_${ch}_status`] = { name: `Replay ${C}: REPLAY / LIVE / DELAY / BUILDING / HOLD` }
		defs[`replay_${ch}_on_air`] = { name: `Replay ${C}: goes out, on Program or Output 2–4 (true/false)` }
		defs[`replay_${ch}_locked`] = { name: `Replay ${C}: Delay locked (true/false)` }
		defs[`replay_${ch}_camera`] = { name: `Replay ${C}: camera (1–4)` }
		defs[`replay_${ch}_max`] = { name: `Replay ${C}: longest Delay the Replay buffer keeps now (h:mm:ss)` }
		defs[`replay_${ch}_warning`] = { name: `Replay ${C}: Delay warning (HongMix's text)` }
	}
	defs.frame_loss_state = { name: 'Frame loss: none / losing / past (empty = HongMix before 3.0.2)' }
	defs.frame_loss_total = { name: 'Frame loss: frames lost since OK in HongMix (empty = HongMix before 3.0.2)' }
	defs.recording_stopped = { name: 'Recording stopped: which one and why (empty = none)' }
	defs.encoder_load = { name: 'Encoder load in % (empty = not tested or HongMix before 3.0.2)' }
	defs.captions = { name: 'Live Captions running (true/false)' }
	defs.last_error = { name: 'Why HongMix refused the last button (empty = it was accepted)' }
	// 1–16 always exist (empty = no such input): the ready-made ME 2 page has a key for each
	for (let n = 1; n <= 16; n++) defs[`input_${n}_name`] = { name: `Input ${n}: name` }
	for (const i of state?.inputs ?? []) defs[`input_${i.number}_name`] = { name: `Input ${i.number}: name` }
	for (const d of state?.dataSources ?? []) defs[`data_${d.number}_name`] = { name: `Data source ${d.number}: name` }
	;(state?.videoCue?.cues ?? []).forEach((_, k) => (defs[`vc_cue_${k + 1}_name`] = { name: `Video Cue: cue ${k + 1} name` }))
	for (const p of morePlayers(state)) {
		const n = p.player, vc = `Video Cue ${n}`
		defs[`vc${n}_live_name`] = { name: `${vc}: cue on air` }
		defs[`vc${n}_next_name`] = { name: `${vc}: next cue (GO starts it)` }
		defs[`vc${n}_next_number`] = { name: `${vc}: next cue number` }
		defs[`vc${n}_remaining`] = { name: `${vc}: time left of the cue on air (m:ss)` }
		defs[`vc${n}_progress`] = { name: `${vc}: how far the cue on air is (0–100, for a gauge)` }
		;(p.cues ?? []).forEach((_, k) => (defs[`vc${n}_cue_${k + 1}_name`] = { name: `${vc}: cue ${k + 1} name` }))
	}
	;(state?.talent?.messages ?? []).forEach((_, k) => (defs[`talent_msg_${k + 1}`] = { name: `Talent Cue: message ${k + 1}` }))
	for (const m of state?.multiLayouts ?? []) {
		m.scenes.forEach((_, k) => (defs[`ml${m.input}_scene_${k + 1}_name`] = { name: `MultiLayout ${m.input}: scene ${k + 1} name` }))
	}
	for (const m of state?.multiLayouts ?? []) {
		defs[`ml${m.input}_scene_name`] = { name: `MultiLayout ${m.input} (${m.name}): scene on air` }
	}
	// CCU (HongMix 2.9.6+)
	Object.assign(defs, {
		ccu_cam: { name: 'CCU: selected camera (CAM key number, 0 = none)' },
		ccu_name: { name: 'CCU: selected camera name' },
		ccu_ip: { name: 'CCU: selected camera address' },
		ccu_type: { name: 'CCU: selected camera protocol' },
		ccu_iris: { name: 'CCU: selected camera iris' },
		ccu_gain: { name: 'CCU: selected camera gain' },
		ccu_shutter: { name: 'CCU: selected camera shutter' },
		ccu_wb: { name: 'CCU: selected camera white balance' },
		ccu_tint: { name: 'CCU: selected camera tint' },
		ccu_nd: { name: 'CCU: selected camera ND filter' },
		ccu_master_black: { name: 'CCU: selected camera master black' },
		ccu_sat: { name: 'CCU: selected camera saturation' },
		ccu_contrast: { name: 'CCU: selected camera contrast' },
		ccu_hue: { name: 'CCU: selected camera hue' },
		ccu_panel: { name: 'CCU: panel ACTIVE / LOCKED' },
	})
	for (const cam of ccuCameras(state)) {
		const n = cam.cam
		defs[`ccu${n}_name`] = { name: `CCU CAM ${n}: name` }
		defs[`ccu${n}_ip`] = { name: `CCU CAM ${n}: address` }
		defs[`ccu${n}_type`] = { name: `CCU CAM ${n}: protocol` }
		for (const k of CCU_KEY_VARS) defs[`ccu${n}_${k}`] = { name: `CCU CAM ${n}: ${k}` }
	}
	// Phone intercom and recording pause (HongMix 3.0.7+)
	Object.assign(defs, {
		intercom_on: { name: 'Intercom running (true/false)' },
		intercom_connected: { name: 'Intercom: people connected' },
		intercom_talking_to: { name: 'Intercom: who I am talking to (numbers, all, directors)' },
		intercom_calls: { name: 'Intercom: calls waiting' },
		intercom_calling_number: { name: 'Intercom: number of the newest call' },
		intercom_calling_name: { name: 'Intercom: name of the newest call' },
		recording_paused: { name: 'Recording pause: "PAUSED 1:05", "2 PAUSED" or empty' },
		multicorder_paused: { name: 'MultiCorder pause: "PAUSED 1:05", "2 PAUSED" or empty' },
	})
	for (const s of intercomSeats(state)) {
		if (!(s.number > 0)) continue
		const id = `intercom_${s.number}`, who = `Intercom ${s.number}`
		defs[`${id}_name`] = { name: `${who}: name (or role)` }
		defs[`${id}_role`] = { name: `${who}: role` }
		defs[`${id}_status`] = { name: `${who}: OFFLINE / CALLING / TALK / SPEAKS / ON AIR / NEXT / MIC OFF / READY` }
		defs[`${id}_connected`] = { name: `${who}: connected (true/false)` }
		defs[`${id}_talking`] = { name: `${who}: is talking (true/false)` }
		defs[`${id}_calling`] = { name: `${who}: is calling (true/false)` }
		defs[`${id}_muted`] = { name: `${who}: microphone off (true/false)` }
		defs[`${id}_tally`] = { name: `${who}: tally (program / preview / off / unknown)` }
		defs[`${id}_ping`] = { name: `${who}: ping in ms (empty = not known)` }
		defs[`${id}_volume`] = { name: `${who}: volume I hear (0–100)` }
	}
	// Virtual PTZ (HongMix 3.0.0+): the selected one, and per Virtual PTZ input
	defs.vptz_selected = { name: 'Virtual PTZ: selected input number (0 = none)' }
	defs.vptz_selected_name = { name: 'Virtual PTZ: selected input name' }
	for (const v of state?.virtualPTZ ?? []) {
		const n = v.input
		defs[`vptz_${n}_zoom`] = { name: `Virtual PTZ ${n}: zoom (1.0 = whole picture)` }
		defs[`vptz_${n}_mode`] = { name: `Virtual PTZ ${n}: auto / manual` }
		defs[`vptz_${n}_face`] = { name: `Virtual PTZ ${n}: followed person (A–D, empty = manual)` }
		defs[`vptz_${n}_status`] = { name: `Virtual PTZ ${n}: short status for a key (e.g. "AUTO B", "2.0x")` }
	}
	return defs
}

/** CCU controls (HongMix API names) and their panel labels; `onoff` ones take on / off, the rest a number. */
export const CCU_CONTROLS = [
	['iris', 'Iris'], ['gain', 'Gain'], ['shutter', 'Shutter'], ['nd', 'ND filter'], ['wb', 'White balance'], ['tint', 'Tint'],
	['masterblack', 'Master black'], ['whiter', 'White R'], ['whiteg', 'White G'], ['whiteb', 'White B'],
	['gammar', 'Gamma R'], ['gammag', 'Gamma G'], ['gammab', 'Gamma B'], ['blackr', 'Black R'], ['blackg', 'Black G'], ['blackb', 'Black B'],
	['saturation', 'Saturation'], ['contrast', 'Contrast'], ['hue', 'Hue'],
	['detail', 'Detail (on / off)'], ['knee', 'Knee (on / off)'], ['bars', 'Colour bars (on / off)'], ['autoiris', 'Auto iris (on / off)'],
].map(([id, label]) => ({ id, label, onoff: ['detail', 'knee', 'bars', 'autoiris'].includes(id) }))

/** The CCU cameras HongMix lists (HongMix 2.9.6+), else []. */
export const ccuCameras = (state) => state?.ccu?.cameras ?? []

/** The camera for a camera option: '' = the CCU's selected one, else a HongMix input number. null if none. */
export function ccuCamera(state, option) {
	const cams = ccuCameras(state)
	if (option === undefined || option === null || option === '') {
		return cams.find((x) => x.selected) ?? cams.find((x) => x.cam === state?.ccu?.selected) ?? null
	}
	return cams.find((x) => x.input === Number(option)) ?? null
}

const ccuSupports = (cam, control) =>
	!!cam && (!!cam.supported?.includes(control) || control in (cam.values ?? {}))

/** Variable ids of the selected camera, and the control whose value string each one shows. */
const CCU_SELECTED_VARS = {
	ccu_iris: 'iris', ccu_gain: 'gain', ccu_shutter: 'shutter', ccu_wb: 'wb', ccu_tint: 'tint', ccu_nd: 'nd',
	ccu_master_black: 'masterblack', ccu_sat: 'saturation', ccu_contrast: 'contrast', ccu_hue: 'hue',
}
const CCU_KEY_VARS = ['iris', 'gain', 'shutter', 'wb', 'nd']

/** 0–100: share of `total` already used when `left` remains; 0 when unknown. */
export function percentUsed(left, total) {
	if (!(total > 0) || typeof left !== 'number' || left < 0) return 0
	return Math.round(Math.min(100, Math.max(0, (1 - left / total) * 100)))
}

export function variableValues(state) {
	if (!state) return {}
	const vc = state.videoCue ?? {}
	const t = state.talent ?? {}
	const v = {
		program_number: state.program ?? 0,
		program_name: inputName(state, state.program),
		preview_number: state.preview ?? 0,
		preview_name: inputName(state, state.preview),
		recording: String(!!state.recording),
		streaming: String(!!state.streaming),
		vc_live_name: vc.liveName ?? '',
		vc_next_name: vc.nextName ?? '',
		vc_next_number: vc.selected ?? 0,
		vc_remaining: clock(vc.remaining, { unknownBelowZero: true }),
		vc_progress: percentUsed(vc.remaining, vc.length),
		talent_time: t.timerText ?? clock(t.remaining),
		talent_phase: t.phase ?? '',
		talent_progress: t.countUp ? 0 : percentUsed(Math.max(0, t.remaining ?? 0), t.duration),
		talent_message: t.message ?? '',
		held_changes: state.heldChanges ?? 0,
		me2_on: String(!!state.me2?.on),
		me2_program: state.me2?.on ? (state.me2.program ?? 0) : 0,
		me2_program_name: state.me2?.on ? inputName(state, state.me2.program) : '',
		me2_preview: state.me2?.on ? (state.me2.preview ?? 0) : 0,
		me2_preview_name: state.me2?.on ? inputName(state, state.me2.preview) : '',
		captions: String(!!state.captions),
		frame_loss_state: state.alerts?.frameLoss.look ?? '',
		frame_loss_total: state.alerts?.frameLoss.total ?? '',
		encoder_load: state.alerts?.encoderLoad ?? '',
		recording_stopped: stoppedRecordings(state)
			.map((s) => [s.kind === 'recording' && s.name ? s.name : (STOP_KINDS[s.kind] ?? s.kind), s.kind === 'multiCorder' ? s.name : '', s.why].filter(Boolean).join(' '))
			.join(', '),
		data_stale: String(staleSources(state).length > 0),
		data_stale_count: staleSources(state).length,
	}
	for (const d of state.replayDelay ?? []) {
		const ch = String(d.channel ?? '').toLowerCase()
		if (ch !== 'a' && ch !== 'b') continue
		v[`replay_${ch}_mode`] = d.mode ?? ''
		v[`replay_${ch}_delay`] = d.mode === 'delay' ? hms(d.delay) : ''
		v[`replay_${ch}_distance`] = d.mode === 'delay' ? hms(d.distance) : ''
		v[`replay_${ch}_delay_seconds`] = d.mode === 'delay' ? Math.floor(d.delay ?? 0) : 0
		v[`replay_${ch}_distance_seconds`] = d.mode === 'delay' ? Math.floor(d.distance ?? 0) : 0
		v[`replay_${ch}_status`] = delayStatus(d)
		v[`replay_${ch}_on_air`] = String(!!d.onAir)
		v[`replay_${ch}_locked`] = String(!!d.locked)
		v[`replay_${ch}_camera`] = d.camera ?? ''
		v[`replay_${ch}_max`] = hms(d.max)
		v[`replay_${ch}_warning`] = d.warning ?? ''
	}
	for (const d of state.dataSources ?? []) v[`data_${d.number}_name`] = d.name
	for (let n = 1; n <= 16; n++) v[`input_${n}_name`] = ''
	for (const i of state.inputs ?? []) v[`input_${i.number}_name`] = i.name
	;(vc.cues ?? []).forEach((n, k) => (v[`vc_cue_${k + 1}_name`] = n))
	for (const p of morePlayers(state)) {
		const n = p.player
		v[`vc${n}_live_name`] = p.liveName ?? ''
		v[`vc${n}_next_name`] = p.nextName ?? ''
		v[`vc${n}_next_number`] = p.selected ?? 0
		v[`vc${n}_remaining`] = clock(p.remaining, { unknownBelowZero: true })
		v[`vc${n}_progress`] = percentUsed(p.remaining, p.length)
		;(p.cues ?? []).forEach((name, k) => (v[`vc${n}_cue_${k + 1}_name`] = name))
	}
	;(t.messages ?? []).forEach((n, k) => (v[`talent_msg_${k + 1}`] = n))
	for (const m of state.multiLayouts ?? []) m.scenes.forEach((n, k) => (v[`ml${m.input}_scene_${k + 1}_name`] = n))
	for (const m of state.multiLayouts ?? []) v[`ml${m.input}_scene_name`] = m.sceneName ?? ''
	// CCU: the selected camera's value strings ('' when missing), then every CAM key
	const sel = ccuCamera(state, '')
	v.ccu_cam = sel?.cam ?? 0
	v.ccu_name = sel?.name ?? ''
	v.ccu_ip = sel?.ip ?? ''
	v.ccu_type = sel?.type ?? ''
	for (const [id, control] of Object.entries(CCU_SELECTED_VARS)) v[id] = sel?.values?.[control] ?? ''
	v.ccu_panel = state.ccu ? (state.ccu.panelActive ? 'ACTIVE' : 'LOCKED') : ''
	for (const cam of ccuCameras(state)) {
		const n = cam.cam
		v[`ccu${n}_name`] = cam.name ?? ''
		v[`ccu${n}_ip`] = cam.ip ?? ''
		v[`ccu${n}_type`] = cam.type ?? ''
		for (const k of CCU_KEY_VARS) v[`ccu${n}_${k}`] = cam.values?.[k] ?? ''
	}
	const ic = state.intercom
	v.intercom_on = String(!!ic?.on)
	v.intercom_connected = ic?.connected ?? 0
	v.intercom_talking_to = ic?.talkingTo ?? ''
	v.intercom_calls = ic?.calls ?? 0
	v.intercom_calling_number = ic?.calling || ''
	v.intercom_calling_name = ic?.callingName ?? ''
	for (const s of intercomSeats(state)) {
		if (!(s.number > 0)) continue
		const id = `intercom_${s.number}`
		v[`${id}_name`] = s.name || s.role || ''
		v[`${id}_role`] = s.role ?? ''
		v[`${id}_status`] = intercomStatus(s, ic?.on)
		v[`${id}_connected`] = String(!!s.connected)
		v[`${id}_talking`] = String(!!s.speaking)
		v[`${id}_calling`] = String(!!s.calling)
		v[`${id}_muted`] = String(!!s.muted)
		v[`${id}_tally`] = s.tally ?? ''
		v[`${id}_ping`] = s.ping >= 0 ? s.ping : ''
		v[`${id}_volume`] = s.volume ?? '–'
	}
	v.recording_paused = pausedText(state.recordingPaused, state.recordingPausedCount, state.recordingPausedSeconds)
	v.multicorder_paused = pausedText(state.multiCorderPaused, state.multiCorderPausedCount, state.multiCorderPausedSeconds)
	const vs = state.virtualPTZ ?? []
	const vsel = vs.find((x) => x.selected)
	v.vptz_selected = vsel?.input ?? 0
	v.vptz_selected_name = vsel?.name ?? ''
	for (const x of vs) {
		v[`vptz_${x.input}_zoom`] = Number(x.zoom ?? 1).toFixed(1)
		v[`vptz_${x.input}_mode`] = x.mode ?? ''
		v[`vptz_${x.input}_face`] = x.face ?? ''
		v[`vptz_${x.input}_status`] = x.following ? `AUTO ${x.face}` : `${Number(x.zoom ?? 1).toFixed(1)}x`
	}
	return v
}

const allDelays = (state, channel, test) => {
	const list = replayDelays(state, channel)
	return list.length > 0 && list.every((d) => !!test(d))
}

/** The input number an "Input" option means, as HongMix reads it: a number, a key, or the name (any case).
 *  '' = 0, unknown = NaN (never matches). */
export function inputNumber(state, ref) {
	const s = String(ref ?? '').trim()
	if (!s) return 0
	const list = state?.inputs ?? []
	const low = s.toLowerCase()
	const named = list.find((i) => String(i.name ?? '').toLowerCase() === low)
	if (/^\d+$/.test(s) && (Number(s) <= list.length || !named)) return Number(s)
	const found = list.find((i) => String(i.key ?? '').toLowerCase() === low) ?? named
	return found ? found.number : NaN
}

/** Boolean feedback answers, by feedback id. `o` = the feedback's options. */
export function feedbackState(state, id, o = {}, now = Date.now()) {
	if (!state) return false
	const input = () => inputNumber(state, o.input)
	switch (id) {
		case 'program':
			return state.program === input()
		case 'preview':
			return state.preview === input()
		case 'tally': // on air in any way (Program, overlay, layer, MultiLayout box)
			return state.inputs?.find((i) => i.number === input())?.tally === 1
		case 'overlay':
			return !!state.overlays?.find((x) => x.channel === Number(o.channel))?.on
		case 'recording':
			return !!state.recording
		case 'streaming':
			return !!state.streaming
		case 'stream_disconnected': // older HongMix without the field: never orange
			return !!state.streaming && state.streamConnected === false
		case 'ftb':
			return !!state.ftb
		case 'muted':
			return !!state.inputs?.find((i) => i.number === input())?.muted
		case 'ptz_tracking':
			return !!state.inputs?.find((i) => i.number === input())?.ptzTracking
		case 'vc_live':
			return (cuePlayer(state, o.player)?.live ?? 0) > 0
		case 'vc_cue_live':
			return cuePlayer(state, o.player)?.live === Number(o.cue)
		case 'vc_cue_next':
			return cuePlayer(state, o.player)?.selected === Number(o.cue)
		case 'aux_source': {
			// source: an input number, or Program / Preview / Clean / ME2 / MultiView / Alpha
			const a = state.aux?.find((x) => x.aux === Number(o.aux))
			if (!a) return false
			const s = String(o.source ?? '')
			if (/^\d+$/.test(s)) return a.input === inputNumber(state, s)
			return a.source.toLowerCase() === s.toLowerCase() || (a.input > 0 && a.input === inputNumber(state, s))
		}
		case 'ml_scene':
			return state.multiLayouts?.find((m) => m.input === input())?.scene === Number(o.scene)
		case 'talent_running':
			return !!state.talent?.running
		case 'talent_phase':
			return state.talent?.phase === o.phase
		case 'talent_message':
			return (state.talent?.messages ?? [])[Number(o.message) - 1] === state.talent?.message && !!state.talent?.message
		case 'changes_waiting':
			return (state.heldChanges ?? 0) > 0
		case 'changes_on_take':
			return state.changesDirectLive === false
		// ME 2: everything is off while ME 2 is off (older HongMix: no "me2" at all)
		case 'me2_on':
			return !!state.me2?.on
		case 'me2_program':
			return !!state.me2?.on && state.me2.program === input()
		case 'me2_preview':
			return !!state.me2?.on && state.me2.preview === input()
		case 'me2_ftb':
			return !!state.me2?.on && !!state.me2.ftb
		case 'master_ftb':
			return !!state.me2?.on && !!state.master?.ftb
		case 'me2_follow':
			return !!state.me2?.on && !!state.me2.follow
		// CCU (HongMix 2.9.6+): camera option '' = the selected camera; "tally" is "program" / "preview" / ""
		case 'ccu_tally_program':
			return ccuCamera(state, o.camera)?.tally === 'program'
		case 'ccu_tally_preview':
			return ccuCamera(state, o.camera)?.tally === 'preview'
		case 'ccu_selected': {
			const cam = ccuCamera(state, o.camera)
			return !!cam && (cam.selected === true || cam.cam === state.ccu?.selected)
		}
		case 'ccu_auto_iris':
			return !!ccuCamera(state, o.camera)?.autoIris
		case 'ccu_bars':
			return ccuCamera(state, o.camera)?.values?.bars === 'ON'
		case 'ccu_detail':
			return ccuCamera(state, o.camera)?.values?.detail === 'ON'
		case 'ccu_knee':
			return ccuCamera(state, o.camera)?.values?.knee === 'ON'
		case 'ccu_calling':
			return !!ccuCamera(state, o.camera)?.calling
		case 'ccu_panel_active':
			return !!state.ccu?.panelActive
		case 'ccu_coarse':
			return !!state.ccu?.coarse
		case 'ccu_supported':
			return ccuSupports(ccuCamera(state, o.camera), o.control)
		case 'ccu_unsupported': { // for greying a button: only when a camera is there and lacks the control
			const cam = ccuCamera(state, o.camera)
			return !!cam && !ccuSupports(cam, o.control)
		}
		case 'ccu_value': {
			const n = ccuCamera(state, o.camera)?.numbers?.[o.control]
			const want = Number(o.value)
			if (typeof n !== 'number' || o.value === '' || Number.isNaN(want)) return false
			return o.op === 'gt' ? n > want : o.op === 'lt' ? n < want : n === want
		}
		// Replay Delay (HongMix 3.0.2; older HongMix: no replayDelay, never on)
		// 'AB': every channel in Delay mode must agree; on air and warning light for either one
		case 'replay_delay_on':
			if (String(o.channel).toUpperCase() === 'AB') return replayDelays(state, 'AB').length === 2
			return replayDelay(state, o.channel)?.mode === 'delay'
		case 'replay_delay_held':
			return allDelays(state, o.channel, (d) => d.held)
		case 'replay_delay_live':
			return allDelays(state, o.channel, (d) => delayStatus(d) === 'LIVE')
		case 'replay_delay_locked':
			return allDelays(state, o.channel, (d) => d.locked)
		case 'replay_delay_building':
			return allDelays(state, o.channel, (d) => d.mode === 'delay' && d.building && !d.held)
		case 'replay_delay_running':
			return allDelays(state, o.channel, (d) => delayStatus(d) === 'DELAY')
		case 'replay_delay_on_air':
			return replayDelays(state, o.channel).some((d) => d.mode === 'delay' && d.onAir)
		case 'replay_delay_warning':
			return replayDelays(state, o.channel).some((d) => !!d.warning)
		case 'replay_recording':
			return !!state.replayRecording
		case 'captions':
			return !!state.captions
		// alerts (HongMix 3.0.2; older HongMix: no `alerts`, only an output's own error)
		case 'frame_loss':
			return o.when === 'any' ? ['losing', 'past'].includes(state.alerts?.frameLoss.look) : state.alerts?.frameLoss.look === 'losing'
		case 'recording_stopped':
			return stoppedRecordings(state, o.kind).length > 0
		case 'encoder_load': {
			const load = state.alerts?.encoderLoad
			return typeof load === 'number' && load > Number(o.percent ?? 100)
		}
		// data sources (HongMix 3.0.0; older HongMix: no dataSources, never on)
		case 'data_stale':
			return staleSources(state, o.source).length > 0
		case 'data_freeze': {
			const want = String(o.source ?? '').trim().toLowerCase()
			return (state.dataSources ?? []).some((d) => d.freezeOnAir && (!want || String(d.name).toLowerCase() === want))
		}
		// Turn On Features (HongMix 3.0.1+): on / locked (in use, can't be turned off now)
		case 'feature_on':
			return !!(state.features ?? []).find((f) => f.id === String(o.feature ?? '').toLowerCase())?.on
		case 'feature_locked':
			return !!(state.features ?? []).find((f) => f.id === String(o.feature ?? '').toLowerCase())?.locked
		// Phone intercom (HongMix 3.0.7+; older HongMix: no `intercom`, never on)
		case 'intercom_talking': {
			const who = String(o.number).trim().toLowerCase()
			if (who === 'all') return !!state.intercom?.talkAll
			if (who === 'directors') return !!state.intercom?.talkDirectors
			return !!intercomSeat(state, o.number)?.talk
		}
		case 'intercom_program':
			return !!state.intercom?.on && intercomSeat(state, o.number)?.tally === 'program'
		case 'intercom_preview':
			return !!state.intercom?.on && intercomSeat(state, o.number)?.tally === 'preview'
		case 'intercom_calling':
			return intercomCalls(state)
		case 'intercom_call_from':
			return !!intercomSeat(state, o.number)?.calling && (o.blink === false || Math.floor(now / BLINK_MS) % 2 === 0)
		case 'intercom_offline':
			return !intercomSeat(state, o.number)?.connected
		case 'intercom_speaking':
			return !!intercomSeat(state, o.number)?.speaking
		case 'intercom_muted':
			return !!intercomSeat(state, o.number)?.muted
		case 'intercom_not_heard':
			return !!state.intercom?.on && intercomSeat(state, o.number)?.listen === false
		case 'intercom_mic_muted':
			return !!state.intercom?.on && !!state.intercom.micMuted
		case 'intercom_sound_muted':
			return !!state.intercom?.on && !!state.intercom.soundMuted
		case 'intercom_picture_off':
			return !!state.intercom?.on && state.intercom.picture === false
		case 'intercom_on':
			return !!state.intercom?.on
		// Recording pause (HongMix 3.0.7+; older HongMix: no such fields, never on)
		case 'recording_paused':
			return !!state.recordingPaused
		case 'recording_part_paused':
			return !state.recordingPaused && state.recordingPausedCount > 0
		case 'multicorder_paused':
			return !!state.multiCorderPaused
		case 'multicorder_part_paused':
			return !state.multiCorderPaused && state.multiCorderPausedCount > 0
		// Virtual PTZ: input '' = the one selected in HongMix
		case 'vptz_following':
			return !!vptzOf(state, o.input)?.following
		case 'vptz_face': {
			const x = vptzOf(state, o.input)
			return !!x?.following && x.face === o.face
		}
		case 'vptz_on_air':
			return !!vptzOf(state, o.input)?.onAir
		case 'vptz_selected':
			return !!vptzOf(state, o.input)?.selected
		default:
			return false
	}
}

/** One number of the phone intercom (HongMix 3.0.7+). */
export function intercomSeat(state, number) {
	const n = Number(number)
	return n > 0 ? (state?.intercom?.seats ?? []).find((s) => s.number === n) : undefined
}

/** How long a blinking key is lit, and dark. */
export const BLINK_MS = 500
/** Someone calls the director. */
export const intercomCalls = (state) => !!state.intercom?.on && (state.intercom.calls > 0 || !!state.intercom.callingName)

/** The numbers of HongMix; without any, 1–4 as on the ready-made keys, which would show $NA otherwise. */
export function intercomSeats(state) {
	const l = (state?.intercom?.seats ?? []).filter((s) => s.number > 0)
	return l.length ? l : [1, 2, 3, 4].map((number) => ({ number }))
}
/** One word for a key, the most urgent first (the color never stands alone). */
export function intercomStatus(s, on = true) {
	if (!on || !s?.connected) return 'OFFLINE'
	if (s.calling) return 'CALLING'
	if (s.talk) return 'TALK'
	if (s.speaking) return 'SPEAKS'
	if (s.tally === 'program') return 'ON AIR'
	if (s.tally === 'preview') return 'NEXT'
	return s.muted ? 'MIC OFF' : 'READY'
}

/** Paused recordings in words: "PAUSED 1:05", "2 PAUSED" or ''. The time needs `recordingPausedSeconds` from HongMix. */
export function pausedText(all, count, seconds) {
	if (!(count > 0) && !all) return ''
	return (all ? 'PAUSED' : `${count} PAUSED`) + (typeof seconds === 'number' && seconds >= 0 ? ` ${hms(seconds)}` : '')
}

/** A Virtual PTZ entry by input number; '' / 0 = the one selected in HongMix. */
export function vptzOf(state, input) {
	const list = state?.virtualPTZ ?? []
	const n = inputNumber(state, input)
	if (Number.isNaN(n)) return undefined
	return n ? list.find((x) => x.input === n) : list.find((x) => x.selected)
}

/** Lists that shape the action/feedback dropdowns and presets: rebuild those when this changes. */
export function shapeKey(state) {
	if (!state) return ''
	return JSON.stringify([
		(state.inputs ?? []).map((i) => i.name),
		(state.intercom?.seats ?? []).map((s) => s.number),
		state.videoCue?.cues ?? [],
		morePlayers(state).map((p) => [p.player, p.cues ?? []]),
		(state.multiLayouts ?? []).map((m) => [m.input, m.scenes]),
		state.talent?.messages ?? [],
		ccuCameras(state).map((c) => [c.cam, c.input, c.name]),
		(state.dataSources ?? []).map((d) => d.name),
		(state.virtualPTZ ?? []).map((v) => [v.input, v.name]),
	])
}
