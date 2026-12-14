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

/** Players 2, 3, … as HongMix lists them. */
const morePlayers = (state) => (state?.videoCuePlayers ?? []).filter((x) => x.player > 1)

export function inputName(state, number) {
	return state?.inputs?.find((i) => i.number === number)?.name ?? ''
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
	}
	for (const i of state?.inputs ?? []) defs[`input_${i.number}_name`] = { name: `Input ${i.number}: name` }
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
	}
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
	const vs = state.virtualPTZ ?? []
	const sel = vs.find((x) => x.selected)
	v.vptz_selected = sel?.input ?? 0
	v.vptz_selected_name = sel?.name ?? ''
	for (const x of vs) {
		v[`vptz_${x.input}_zoom`] = Number(x.zoom ?? 1).toFixed(1)
		v[`vptz_${x.input}_mode`] = x.mode ?? ''
		v[`vptz_${x.input}_face`] = x.face ?? ''
		v[`vptz_${x.input}_status`] = x.following ? `AUTO ${x.face}` : `${Number(x.zoom ?? 1).toFixed(1)}x`
	}
	return v
}

/** Boolean feedback answers, by feedback id. `o` = the feedback's options. */
export function feedbackState(state, id, o = {}) {
	if (!state) return false
	switch (id) {
		case 'program':
			return state.program === Number(o.input)
		case 'preview':
			return state.preview === Number(o.input)
		case 'tally': // on air in any way (Program, overlay, layer, MultiLayout box)
			return state.inputs?.find((i) => i.number === Number(o.input))?.tally === 1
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
			return !!state.inputs?.find((i) => i.number === Number(o.input))?.muted
		case 'ptz_tracking':
			return !!state.inputs?.find((i) => i.number === Number(o.input))?.ptzTracking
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
			return /^\d+$/.test(s) ? a.input === Number(s) : a.source.toLowerCase() === s.toLowerCase()
		}
		case 'ml_scene':
			return state.multiLayouts?.find((m) => m.input === Number(o.input))?.scene === Number(o.scene)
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
			return !!state.me2?.on && state.me2.program === Number(o.input)
		case 'me2_preview':
			return !!state.me2?.on && state.me2.preview === Number(o.input)
		case 'me2_ftb':
			return !!state.me2?.on && !!state.me2.ftb
		case 'master_ftb':
			return !!state.me2?.on && !!state.master?.ftb
		case 'me2_follow':
			return !!state.me2?.on && !!state.me2.follow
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

/** A Virtual PTZ entry by input number; '' / 0 = the one selected in HongMix. */
export function vptzOf(state, input) {
	const list = state?.virtualPTZ ?? []
	const n = Number(input)
	return n ? list.find((x) => x.input === n) : list.find((x) => x.selected)
}

/** Lists that shape the action/feedback dropdowns and presets: rebuild those when this changes. */
export function shapeKey(state) {
	if (!state) return ''
	return JSON.stringify([
		(state.inputs ?? []).map((i) => i.name),
		state.videoCue?.cues ?? [],
		morePlayers(state).map((p) => [p.player, p.cues ?? []]),
		(state.multiLayouts ?? []).map((m) => [m.input, m.scenes]),
		state.talent?.messages ?? [],
		(state.virtualPTZ ?? []).map((v) => [v.input, v.name]),
	])
}
