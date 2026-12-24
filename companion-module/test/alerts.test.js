import { test } from 'node:test'
import assert from 'node:assert/strict'
import http from 'node:http'
import { parseAlerts } from '../src/alerts.js'
import { feedbackState, variableValues } from '../src/state.js'
import { actionDefinitions } from '../src/actions.js'
import HongMixInstance from '../src/main.js'

// the 3.0.2 elements as APIFunctions.stateXML writes them
const xml = ({ look = 'none', total = 0, rec = 'False', items = '', load = '62' } = {}) =>
	`<vmix><version>27.0.0.0</version><encodeLoad now="${load}" settings="70" asking="" asked="" hevc="false" asks="0" />` +
	`<hmRecordingStop rec="${rec}" text="x">${items}</hmRecordingStop><frameLossNotice look="${look}" total="${total}" /></vmix>`
const ITEM = '<item kind="recording" name="Main &quot;A&quot; &amp; B" why="space" tries="2" gaveUp="False" fileThere="False" />'

test('alerts: parsed from the XML; none in HongMix 3.0.1', () => {
	assert.deepEqual(parseAlerts(xml({ look: 'losing', total: 12, rec: 'True', items: ITEM })), {
		frameLoss: { look: 'losing', total: 12 }, recordingDead: true, encoderLoad: 62,
		stops: [{ kind: 'recording', name: 'Main "A" & B', why: 'space', gaveUp: false }],
	})
	assert.equal(parseAlerts(xml({ load: 'unknown' })).encoderLoad, null)
	assert.equal(parseAlerts('<vmix><version>27.0.0.0</version></vmix>'), null)
	assert.equal(parseAlerts(''), null)
})

test('alerts: feedbacks and variables', () => {
	const s = { alerts: parseAlerts(xml({ look: 'losing', total: 12, items: ITEM, load: '104' })) }
	assert.equal(feedbackState(s, 'frame_loss', { when: 'losing' }), true)
	assert.equal(feedbackState(s, 'recording_stopped', { kind: '' }), true)
	assert.equal(feedbackState(s, 'recording_stopped', { kind: 'replay' }), false)
	assert.equal(feedbackState(s, 'encoder_load', { percent: 100 }), true)
	assert.equal(variableValues(s).frame_loss_total, 12)
	assert.equal(variableValues(s).recording_stopped, 'Main "A" & B disk full')
	const past = { alerts: parseAlerts(xml({ look: 'past', total: 3 })) }
	assert.equal(feedbackState(past, 'frame_loss', { when: 'losing' }), false)
	assert.equal(feedbackState(past, 'frame_loss', { when: 'any' }), true)
	// closed in HongMix, still not recording
	assert.equal(feedbackState({ alerts: parseAlerts(xml({ rec: 'True' })) }, 'recording_stopped', {}), true)
})

test('alerts: HongMix 3.0.1 has no notice; a record output with an error still counts, a stream does not', () => {
	const old = { outputs: [{ name: 'Rec', kind: 'record', error: 'No space left' }, { name: 'YT', kind: 'stream', error: 'x' }] }
	assert.equal(feedbackState(old, 'recording_stopped', { kind: 'recording' }), true)
	assert.equal(variableValues(old).recording_stopped, 'Rec')
	assert.equal(feedbackState({ outputs: [] }, 'recording_stopped', {}), false)
	assert.equal(feedbackState({}, 'frame_loss', { when: 'any' }), false)
	assert.equal(feedbackState({}, 'encoder_load', { percent: 1 }), false)
	assert.equal(variableValues({}).frame_loss_total, '')
})

/** The real module class on a fake HongMix (127.0.0.1, any port) and a fake Companion host. */
async function run(hm, body) {
	const { state, stateXML } = hm
	const asked = []
	const server = http.createServer((req, res) => {
		asked.push(req.url)
		const u = new URL(req.url, 'http://x')
		if (u.pathname === '/companion.json') return res.end(JSON.stringify(state))
		if (u.pathname === '/api/info') return res.end('{"capabilities":[]}')
		if (u.searchParams.get('Function')) {
			const no = u.searchParams.get('Channel') === 'B' ? '' : hm.refuse
			if (no) res.statusCode = 409
			return res.end(no || 'Function completed successfully.')
		}
		res.end(stateXML)
	})
	await new Promise((ok) => server.listen(0, '127.0.0.1', ok))
	const values = {}, logs = []
	const noop = () => {}
	const m = new HongMixInstance({
		_isInstanceContext: true, id: 'test', label: 'hongmix', updateStatus: noop, setActionDefinitions: noop, setFeedbackDefinitions: noop,
		setPresetDefinitions: noop, setVariableDefinitions: noop, checkFeedbacks: noop, checkAllFeedbacks: noop,
		setVariableValues: (v) => Object.assign(values, v),
	})
	m.log = (level, text) => logs.push(`${level} ${text}`)
	try {
		await m.init({ host: '127.0.0.1', port: server.address().port, transport: 'poll', interval: 100 })
		await body({ m, values, logs, asked })
	} finally {
		await m.destroy()
		server.closeAllConnections()
		server.close()
	}
}
const until = async (test) => {
	for (let i = 0; i < 100 && !test(); i++) await new Promise((ok) => setTimeout(ok, 30))
	assert.ok(test(), `not in time: ${test}`)
}

test('module: "Channel A is locked" is in the log and in last_error; the next accepted button clears it', async () => {
	const hm = { state: { inputs: [] }, stateXML: xml(), refuse: 'Channel A is locked' }
	await run(hm, async ({ m, values, logs, asked }) => {
		await m.send('ReplayDelaySet', { Channel: 'A', value: '600' })
		assert.ok(asked.includes('/api/?Function=ReplayDelaySet&Value=600&Channel=A'))
		assert.ok(logs.includes('warn ReplayDelaySet: Channel A is locked'))
		assert.equal(values.last_error, 'Channel A is locked')
		// both channels: B took it, but A's reason stays
		const { replay_delay_hold } = actionDefinitions(null, m.send, m.call, () => {}, () => null)
		await replay_delay_hold.callback({ options: { channel: 'AB', hold: 'On' } })
		assert.ok(asked.some((u) => u.includes('Function=ReplayDelayHold') && u.includes('Channel=B')))
		assert.equal(values.last_error, 'Channel A is locked')
		hm.refuse = undefined
		await m.send('Cut')
		assert.equal(values.last_error, '')
	})
})

test('module: alerts come from the XML and stay when the next state arrives', async () => {
	await run({ state: { inputs: [] }, stateXML: xml({ look: 'losing', total: 7 }) }, async ({ m, values }) => {
		m.state = { inputs: [] }
		m.pollAlerts(m.alertRun)
		await until(() => values.frame_loss_total === 7)
		m.apply({ inputs: [] }, null)
		assert.equal(feedbackState(m.state, 'frame_loss', { when: 'losing' }), true)
	})
})

test('module: HongMix 3.0.1 (no delay, no alert elements) works, nothing lights, no error', async () => {
	await run({ state: { version: '3.0.1', inputs: [{ number: 1, name: 'Cam' }], program: 1 }, stateXML: '<vmix></vmix>' }, async ({ m, values, logs, asked }) => {
		await until(() => values.program_name === 'Cam')
		m.pollAlerts(m.alertRun)
		await until(() => asked.includes('/api'))
		assert.equal(m.alerts, null)
		for (const id of ['replay_delay_on_air', 'replay_delay_building', 'frame_loss', 'recording_stopped', 'encoder_load']) {
			assert.equal(feedbackState(m.state, id, { channel: 'AB' }), false, id)
		}
		assert.deepEqual(logs.filter((l) => /^(warn|error)/.test(l)), [])
	})
})

test('module: HongMix gone and back: the old recording alert is not shown again', async () => {
	const hm = { state: { inputs: [] }, stateXML: xml({ look: 'losing', total: 7, items: ITEM }) }
	await run(hm, async ({ m, values }) => {
		await until(() => m.state)
		m.pollAlerts(++m.alertRun)
		await until(() => m.alerts)
		assert.equal(feedbackState(m.state, 'recording_stopped', { kind: '' }), true)
		clearTimeout(m.alertTimer)
		// gone while an alert question is on its way: its failure must not bring the old answer back
		const get = m.get
		let fail
		m.get = (path) => (path === '/api' ? new Promise((_, no) => (fail = no)) : Promise.reject(new Error('gone')))
		const asking = m.pollAlerts(m.alertRun)
		await until(() => m.state === null)
		assert.equal(m.alerts, null)
		fail(new Error('gone'))
		await asking
		clearTimeout(m.alertTimer)
		assert.equal(m.alerts, null)
		m.get = get // restarted; the alerts are not read yet
		await until(() => m.state)
		assert.equal(feedbackState(m.state, 'recording_stopped', { kind: '' }), false)
		assert.equal(feedbackState(m.state, 'frame_loss', { when: 'any' }), false)
		assert.equal(values.recording_stopped, '')
	})
})
