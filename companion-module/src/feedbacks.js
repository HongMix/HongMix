import { combineRgb } from '@companion-module/base'
import { choices, ccuCameraOption, ccuControlOption, REPLAY_CHANNELS } from './actions.js'
import { feedbackState, inputNumber } from './state.js'
import { FEATURES } from './features.js'
import { compare, inputStateFields, valueAt } from './functions.js'

const RED = { bgcolor: combineRgb(200, 0, 0), color: combineRgb(255, 255, 255) }
const GREEN = { bgcolor: combineRgb(0, 160, 0), color: combineRgb(255, 255, 255) }
const YELLOW = { bgcolor: combineRgb(230, 190, 0), color: combineRgb(0, 0, 0) }
const ORANGE = { bgcolor: combineRgb(255, 140, 0), color: combineRgb(0, 0, 0) }
const BLUE = { bgcolor: combineRgb(43, 134, 255), color: combineRgb(255, 255, 255) }
const GREYED = { bgcolor: combineRgb(20, 20, 20), color: combineRgb(90, 90, 90) }

export function feedbackDefinitions(self) {
	const c = choices(self.state)
	const input = { type: 'dropdown', id: 'input', label: 'Input', choices: c.inputs, default: c.inputs[0]?.id ?? '1', allowCustom: true }
	const ccuCam = ccuCameraOption(c)
	const vptzIn = { type: 'dropdown', id: 'input', label: 'Virtual PTZ input (empty = the selected one)', choices: c.vptz, default: '', allowCustom: true }
	const fb = (name, defaultStyle, options = []) => ({ type: 'boolean', name, defaultStyle, options })
	// Video Cue: which player (buttons made before players existed: player 1)
	const cuePlayer = { type: 'number', id: 'player', label: 'Video Cue player', default: 1, min: 1, max: 8 }
	const vcCue = { type: 'dropdown', id: 'cue', label: 'Cue (names: player 1; a number works for any player)', choices: c.cues, default: '1', allowCustom: true }
	const feature = { type: 'dropdown', id: 'feature', label: 'Feature', choices: FEATURES, default: 'hyperdeck', allowCustom: true }
	const seat = { type: 'textinput', id: 'number', label: 'Intercom number, or all', default: '1' }
	const dataSource = { type: 'textinput', id: 'source', label: 'Data source name (empty = any source)', default: '' }
	const replayCh = { type: 'dropdown', id: 'channel', label: 'Channel', choices: REPLAY_CHANNELS, default: 'A' }
	const defs = {
		program: fb('Input is on Program', RED, [input]),
		preview: fb('Input is on Preview', GREEN, [input]),
		tally: fb('Input is on air (Program, overlay, layer or box)', RED, [input]),
		overlay: fb('Overlay channel is on', RED, [{ type: 'dropdown', id: 'channel', label: 'Channel', choices: c.overlays, default: '1' }]),
		muted: fb('Input audio is off', RED, [input]),
		ptz_tracking: fb('PTZ camera is tracking a person', YELLOW, [input]),
		// Turn On Features (HongMix 3.0.1+)
		feature_on: fb('Feature is on (Turn On Features)', GREEN, [feature]),
		feature_locked: fb('Feature is locked: in use, can\'t be turned off', ORANGE, [feature]),
		// Phone intercom (HongMix 3.0.7+)
		intercom_talking: fb('Intercom: I am talking to this number (or all, directors)', BLUE, [seat]),
		intercom_program: fb('Intercom: this number is on air', RED, [seat]),
		intercom_preview: fb('Intercom: this number is next', GREEN, [seat]),
		intercom_calling: fb('Intercom: a call is waiting (anyone)', YELLOW),
		intercom_call_from: fb('Intercom: this number is calling', YELLOW, [seat, { type: 'checkbox', id: 'blink', label: 'Blink', default: true }]),
		intercom_offline: fb('Intercom: this number is not connected', GREYED, [seat]),
		intercom_speaking: fb('Intercom: this number is talking', BLUE, [seat]),
		intercom_muted: fb('Intercom: this number has its microphone off', ORANGE, [seat]),
		intercom_not_heard: fb('Intercom: I am not listening to this number', ORANGE, [seat]),
		intercom_sound_muted: fb('Intercom: all intercom sound is off', ORANGE),
		intercom_picture_off: fb('Intercom: the picture for phones is off', ORANGE),
		intercom_on: fb('Intercom is running', { bgcolor: combineRgb(55, 55, 55), color: combineRgb(255, 255, 255) }),
		// Recording pause (HongMix 3.0.7+)
		recording_paused: fb('Recording: every recording is paused', ORANGE),
		recording_part_paused: fb('Recording: some recordings are paused', YELLOW),
		multicorder_paused: fb('MultiCorder: every recording is paused', ORANGE),
		multicorder_part_paused: fb('MultiCorder: some recordings are paused', YELLOW),
		intercom_mic_muted: fb('Intercom: my microphone is muted', ORANGE),
		// Virtual PTZ (HongMix 3.0.0+)
		vptz_following: fb('Virtual PTZ: auto-follow is on', YELLOW, [vptzIn]),
		vptz_face: fb('Virtual PTZ: following this person', GREEN, [vptzIn,
			{ type: 'dropdown', id: 'face', label: 'Person', default: 'A', choices: ['A', 'B', 'C', 'D'].map((f) => ({ id: f, label: f })) }]),
		vptz_on_air: fb('Virtual PTZ: on air (Program)', RED, [vptzIn]),
		vptz_selected: fb('Virtual PTZ: selected in HongMix', ORANGE, [vptzIn]),
		recording: fb('Recording', RED),
		streaming: fb('Streaming', RED),
		stream_disconnected: fb('Stream on but not connected (reconnecting)', ORANGE),
		ftb: fb('Fade to black is on', RED),
		vc_live: fb('Video Cue: a cue is on air', RED, [cuePlayer]),
		vc_cue_live: fb('Video Cue: this cue is on air', RED, [vcCue, cuePlayer]),
		vc_cue_next: fb('Video Cue: this cue is next', GREEN, [vcCue, cuePlayer]),
		aux_source: fb('Aux carries this source', RED, [
			{ type: 'dropdown', id: 'aux', label: 'Aux', choices: c.auxes, default: '1' },
			{ type: 'dropdown', id: 'source', label: 'Source', choices: c.auxSources, default: 'Program', allowCustom: true },
		]),
		ml_scene: fb('MultiLayout: scene is on air', RED, [
			{ type: 'dropdown', id: 'input', label: 'MultiLayout input', choices: c.mls, default: c.mls[0]?.id ?? '1', allowCustom: true },
			{ type: 'number', id: 'scene', label: 'Scene number', default: 1, min: 1, max: 99 },
		]),
		talent_running: fb('Talent Cue: timer running', GREEN),
		talent_phase: fb('Talent Cue: timer phase', ORANGE, [
			{ type: 'dropdown', id: 'phase', label: 'Phase', default: 'warning',
				choices: ['normal', 'warning', 'critical', 'overtime'].map((p) => ({ id: p, label: p })) },
		]),
		talent_message: fb('Talent Cue: this message is on the display', YELLOW, [
			{ type: 'dropdown', id: 'message', label: 'Message', choices: c.messages, default: '1', allowCustom: true },
		]),
		changes_on_take: fb('Changes: On take (changes wait)', YELLOW),
		changes_waiting: fb('Changes: some are waiting for a take', YELLOW),
		// ME 2 (HongMix 2.9.6+): tally colours as in HongMix's ME 2 window
		me2_program: fb('ME 2: input is on ME 2 Program', ORANGE, [input]),
		me2_preview: fb('ME 2: input is on ME 2 Preview', GREEN, [input]),
		me2_on: fb('ME 2 is on', ORANGE),
		me2_ftb: fb('ME 2: fade to black is on', RED),
		master_ftb: fb('Master: fade to black is on', RED),
		me2_follow: fb('ME 2 follows ME 1', YELLOW),
		// CCU (HongMix 2.9.6+): camera '' = the CCU's selected camera
		ccu_tally_program: fb('CCU: camera is on Program', RED, [ccuCam]),
		ccu_tally_preview: fb('CCU: camera is on Preview', GREEN, [ccuCam]),
		ccu_selected: fb('CCU: camera is the selected one', ORANGE, [ccuCam]),
		ccu_auto_iris: fb('CCU: auto iris is on', ORANGE, [ccuCam]),
		ccu_bars: fb('CCU: colour bars are on', ORANGE, [ccuCam]),
		ccu_detail: fb('CCU: detail is on', ORANGE, [ccuCam]),
		ccu_knee: fb('CCU: knee is on', ORANGE, [ccuCam]),
		ccu_calling: fb('CCU: CALL is blinking', RED, [ccuCam]),
		ccu_panel_active: fb('CCU: panel is ACTIVE', ORANGE),
		ccu_coarse: fb('CCU: COARSE is on', ORANGE),
		ccu_supported: fb('CCU: camera has this control', GREEN, [ccuControlOption(), ccuCam]),
		ccu_unsupported: fb('CCU: camera lacks this control (greys the button)', GREYED, [ccuControlOption(), ccuCam]),
		ccu_value: fb('CCU: a control\'s number compares (= / > / <)', ORANGE, [
			ccuControlOption(true),
			{ type: 'dropdown', id: 'op', label: 'Is', default: 'eq', choices: [{ id: 'eq', label: '=' }, { id: 'gt', label: '>' }, { id: 'lt', label: '<' }] },
			{ type: 'textinput', id: 'value', label: 'Number as the panel shows it', default: '0' },
			ccuCam,
		]),
		// data sources (HongMix 3.0.0)
		data_stale: fb('Data: a source is stale or failed (amber)', ORANGE, [dataSource]),
		replay_delay_on: fb('Replay: channel is in Delay mode', ORANGE, [replayCh]),
		replay_delay_held: fb('Replay: Delay is held (delay growing)', YELLOW, [replayCh]),
		replay_delay_live: fb('Replay: Delay is at LIVE (no delay)', RED, [replayCh]),
		replay_delay_locked: fb('Replay: Delay is locked', ORANGE, [replayCh]),
		replay_delay_on_air: fb('Replay: Delay goes out (Program or Output 2–4)', RED, [replayCh]),
		replay_delay_building: fb('Replay: Delay is building up (the picture waits)', YELLOW, [replayCh]),
		replay_delay_running: fb('Replay: Delay runs at its set time', GREEN, [replayCh]),
		replay_delay_warning: fb('Replay: Delay has a warning', ORANGE, [replayCh]),
		replay_recording: fb('Replay: recording', RED),
		captions: fb('Live Captions are running', GREEN),
		// alerts (HongMix 3.0.2+; read every few seconds, see the connection's "Read alerts every")
		frame_loss: fb('Alert: frames are being lost', RED, [
			{ type: 'dropdown', id: 'when', label: 'When', default: 'losing',
				choices: [{ id: 'losing', label: 'Losing now' }, { id: 'any', label: 'Losing now or lost before (until OK in HongMix)' }] },
		]),
		recording_stopped: fb('Alert: a recording stopped (it should run and does not write)', RED, [
			{ type: 'dropdown', id: 'kind', label: 'Which', default: '',
				choices: [{ id: '', label: 'Any' }, { id: 'recording', label: 'Recording' }, { id: 'multiCorder', label: 'MultiCorder' }, { id: 'replay', label: 'Replay' }] },
		]),
		encoder_load: fb('Alert: encoder load is above', ORANGE, [
			{ type: 'number', id: 'percent', label: '% of what this Mac can do', default: 100, min: 1, max: 1000 },
		]),
		data_freeze: fb('Data: freeze while on air is on', RED, [dataSource]),
	}
	for (const [id, d] of Object.entries(defs)) d.callback = (f) => feedbackState(self.state, id, f.options)

	// generated from functions.json's state paths and /api/state (HongMix 2.9.5+)
	const fields = inputStateFields()
	defs.input_state = {
		...fb('Input: a state field is on (from the API state)', RED, [
			input,
			{ type: 'dropdown', id: 'field', label: 'Field', choices: fields.map((f) => ({ id: f, label: f })), default: 'tally', allowCustom: true },
		]),
		callback: (f) => {
			const i = self.state?.inputs?.find((x) => x.number === inputNumber(self.state, f.options.input))
			return compare(i?.[f.options.field], 'truthy')
		},
	}
	defs.state_value = {
		...fb('Any state value (path in /api/state)', RED, [
			{ type: 'textinput', id: 'path', label: 'Path, e.g. outputs.0.running, inputs.2.meterL, buses.1.muted', default: 'recording' },
			{ type: 'dropdown', id: 'op', label: 'Is', default: 'eq',
				choices: [
					{ id: 'eq', label: '=' }, { id: 'ne', label: '≠' }, { id: 'gt', label: '>' }, { id: 'lt', label: '<' },
					{ id: 'truthy', label: 'on / true / not 0' },
				] },
			{ type: 'textinput', id: 'value', label: 'Value', default: 'true' },
		]),
		callback: (f) => compare(valueAt(self.state, f.options.path), f.options.op, f.options.value),
	}
	return defs
}
