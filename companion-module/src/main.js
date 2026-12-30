import { InstanceBase, InstanceStatus, Regex } from '@companion-module/base'
import { actionDefinitions } from './actions.js'
import { feedbackDefinitions } from './feedbacks.js'
import { presetDefinitions } from './presets.js'
import { BLINK_MS, intercomCalls, shapeKey, variableDefinitions, variableValues } from './state.js'
import { TalkHold } from './intercom-hold.js'
import { onlyMeters, stateVariables, stateVariablesKey } from './functions.js'
import { applyPatch } from './patch.js'
import { parseAlerts } from './alerts.js'
import { WSClient } from './wsclient.js'
import { UpgradeScripts } from './upgrades.js'

export { UpgradeScripts }

// Reconnect waits for the push connection: quick at first, then every 10 s while HongMix is away.
const RETRY_MS = [1000, 2000, 5000, 10000]

/**
 * Feedback and variables:
 * - "push" (default): ws://<Mac>:8088/api/ws (HongMix 2.9.5+) sends the whole state, then only what changed.
 *   While it is down the module polls (so the keys stay right) and reconnects by itself.
 * - "poll": GET /api/state (or /companion.json on HongMix before 2.9.5) every `interval` ms, as in 0.2.
 */
export default class HongMixInstance extends InstanceBase {
	state = null
	shape = null
	varKey = ''
	lastValues = {}
	timer = null
	retryTimer = null
	retries = 0
	failures = 0
	ws = null
	pushing = false
	info = null
	alerts = null
	alertTimer = null
	alertMisses = 0
	alertRun = 0

	hold = new TalkHold((fn, value) => this.askHold(fn, value))
	blinkTimer = null

	async init(config) {
		this.config = config
		this.rebuild()
		this.start()
	}

	async destroy() {
		this.stop()
		this.config = null // a poll still in flight then schedules no new one
	}

	async configUpdated(config) {
		this.stop()
		this.config = config
		this.state = null
		this.shape = null
		this.varKey = ''
		this.lastValues = {}
		this.failures = 0
		this.retries = 0
		this.info = null
		this.alerts = null
		this.start()
	}

	getConfigFields() {
		return [
			{ type: 'static-text', id: 'info', width: 12, label: 'HongMix',
				value: 'In HongMix: Settings › Network › Remote control on, allowed: "Devices on the network" ("Links only" blocks Companion). Use the IP of the HongMix Mac.' },
			{ type: 'textinput', id: 'host', label: 'HongMix IP', width: 8, default: '127.0.0.1', regex: Regex.IPV4 },
			{ type: 'number', id: 'port', label: 'HTTP port', width: 4, default: 8088, min: 1, max: 65535 },
			{ type: 'secret-text', id: 'password', label: 'HTTP password (if set in HongMix)', width: 8, default: '' },
			{ type: 'dropdown', id: 'transport', label: 'Feedback', width: 8, default: 'push',
				choices: [
					{ id: 'push', label: 'Push (HongMix 2.9.5+, falls back to polling)' },
					{ id: 'poll', label: 'Polling only' },
				] },
			{ type: 'number', id: 'interval', label: 'Poll every (ms)', width: 4, default: 250, min: 100, max: 5000 },
			{ type: 'number', id: 'alertsEvery', label: 'Read alerts every (s): frame loss, stopped recordings, encoder load (HongMix 3.0.2+; 0 = off)', width: 8, default: 2, min: 0, max: 60 },
		]
	}

	base() {
		return `http://${this.config.host || '127.0.0.1'}:${this.config.port || 8088}`
	}

	headers() {
		const pw = this.config.password
		// HongMix 3.0.2+: on the same Mac this says "not a web page"; from another device HongMix ignores it
		const h = { 'X-HongMix-Local': '1' }
		if (pw) h.Authorization = 'Basic ' + Buffer.from(`companion:${pw}`).toString('base64')
		return h
	}

	async get(path) {
		const r = await fetch(this.base() + path, { headers: this.headers(), signal: AbortSignal.timeout(2000) })
		if (r.status === 401) throw Object.assign(new Error('Wrong password'), { answered: true })
		if (!r.ok) throw Object.assign(new Error((await r.text()).trim() || `HTTP ${r.status}`), { answered: true }) // HongMix puts the reason in the body
		return r
	}

	/** One API call; when HongMix refuses, its reason goes to the Companion log and to $(…:last_error)
	 *  (`keepError`: a later call of the same button, so it doesn't clear the reason of an earlier one). `extra`: more parameters (Player, Duration…). */
	send = async (fn, { input, value, player, ...extra } = {}, { keepError = false } = {}) => {
		const q = new URLSearchParams({ Function: fn })
		let ok = true
		if (input !== undefined && input !== '') q.set('Input', String(input))
		if (value !== undefined && value !== '') q.set('Value', String(value))
		if (player !== undefined && player !== '' && Number(player) > 1) q.set('Player', String(player))
		for (const [k, v] of Object.entries(extra)) if (v !== undefined && v !== '') q.set(k, String(v))
		try {
			await this.get('/api/?' + q)
			if (!keepError) this.setVariableValues({ last_error: '' })
		} catch (e) {
			this.log('warn', `${fn}: ${e.message}`)
			this.setVariableValues({ last_error: e.message })
			ok = e.answered === true // false = HongMix never got it (or its answer got lost)
		}
		if (!this.pushing) this.poll(true) // show the result on the keys at once (push brings it by itself)
		return ok
	}

	/** For held talk keys: true = done, false = HongMix said no, null = not reached. */
	async askHold(fn, value) {
		if (!this.config) return null
		try {
			await this.get('/api/?' + new URLSearchParams({ Function: fn, Value: value }))
			return true
		} catch (e) {
			this.log('warn', `${fn}: ${e.message}`)
			this.setVariableValues({ last_error: e.message })
			return e.answered ? false : null
		}
	}

	/** Keys of waiting intercom calls blink; the timer runs only while someone calls. */
	blink() {
		const on = !!this.state && intercomCalls(this.state)
		if (on && !this.blinkTimer) this.blinkTimer = setInterval(() => this.checkFeedbacks('intercom_call_from'), BLINK_MS)
		if (!on && this.blinkTimer) {
			clearInterval(this.blinkTimer)
			this.blinkTimer = null
		}
	}

	/** Generated actions: parameters by their API names (Input, Value, Duration, Player…). */
	call = (fn, params) => {
		const { Input, Value, ...rest } = params
		return this.send(fn, { input: Input, value: Value, ...rest })
	}

	// ------------------------------------------------------------ connection

	start() {
		this.updateStatus(InstanceStatus.Connecting)
		this.poll()
		this.alertMisses = 0
		this.pollAlerts(++this.alertRun)
		if ((this.config.transport ?? 'push') === 'push') this.openPush()
		else {
			// polling only: still read /api/state when this HongMix has it (more variables)
			this.get('/api/info')
				.then((r) => r.json())
				.then((info) => this.config && (this.config.transport ?? 'push') !== 'push' && (this.info = info))
				.catch(() => {})
		}
	}

	stop() {
		this.hold.stop()
		clearInterval(this.blinkTimer)
		this.blinkTimer = null
		clearTimeout(this.timer)
		clearTimeout(this.retryTimer)
		clearTimeout(this.alertTimer)
		this.alertRun++ // an answer still on its way is ignored
		this.timer = this.retryTimer = this.alertTimer = null
		const ws = this.ws
		this.ws = null
		this.pushing = false
		ws?.removeAllListeners()
		ws?.on('error', () => {})
		ws?.end('stopped')
	}

	async openPush() {
		if (!this.config) return
		// HongMix before 2.9.5 has no push: stay on polling, ask again in a while (it may be updated)
		if (!this.info) {
			try {
				this.info = await (await this.get('/api/info')).json()
			} catch {
				return this.retryPush()
			}
		}
		if (!this.config) return
		if (!(this.info.capabilities ?? []).includes('websocket')) {
			this.log('info', 'This HongMix has no state push (2.9.5+): polling')
			this.info = null
			return this.retryPush(60000)
		}
		const ws = (this.ws = new WSClient({
			host: this.config.host || '127.0.0.1',
			port: this.config.port || 8088,
			path: this.info.endpoints?.websocket ?? '/api/ws',
			headers: this.headers(),
		}))
		ws.on('open', () => {
			this.retries = 0
			this.log('debug', 'state push connected')
		})
		ws.on('message', (m) => this.onPush(m))
		ws.on('close', (reason) => {
			if (this.ws !== ws) return
			this.ws = null
			const was = this.pushing
			this.pushing = false
			if (was) this.log('warn', `state push lost (${reason}): polling until it is back`)
			if (reason === 'Wrong password' || reason.startsWith('Not allowed')) this.updateStatus(InstanceStatus.ConnectionFailure, reason)
			if (this.config) {
				clearTimeout(this.timer)
				this.poll()
				this.retryPush()
			}
		})
		ws.connect()
	}

	retryPush(ms) {
		if (!this.config || (this.config.transport ?? 'push') !== 'push') return
		clearTimeout(this.retryTimer)
		const wait = ms ?? RETRY_MS[Math.min(this.retries++, RETRY_MS.length - 1)]
		this.retryTimer = setTimeout(() => this.openPush(), wait)
	}

	onPush(text) {
		let msg
		try {
			msg = JSON.parse(text)
		} catch {
			return
		}
		if (msg.state) {
			this.pushing = true
			this.failures = 0 // HongMix is back: the next loss must grey the keys again
			clearTimeout(this.timer) // the push carries everything now
			this.timer = null
			this.apply(msg.state, null)
		} else if (msg.patch && this.state && this.pushing) {
			this.apply(applyPatch(this.state, msg.patch), Object.keys(msg.patch))
		}
	}

	async poll(once = false) {
		if (!once) clearTimeout(this.timer)
		if (this.pushing && !once) return
		try {
			// /api/state when HongMix has it (2.9.5+: more variables), else /companion.json
			const r = await this.get(this.info?.endpoints?.state ?? '/companion.json')
			const state = await r.json()
			if (this.pushing) return // the push took over meanwhile
			this.failures = 0
			this.apply(state, null)
		} catch (e) {
			if (this.pushing) return // a late miss while the push is up doesn't count
			this.failures++
			if (this.failures === 3) {
				// three misses in a row before the keys go grey, so one slow answer doesn't flash the deck
				this.updateStatus(InstanceStatus.ConnectionFailure, e.message)
				this.state = null
				this.blink()
				this.alerts = null // HongMix may come back restarted: an old "recording stopped" must not
				this.lastValues = {}
				this.checkAllFeedbacks()
			}
		}
		if (!once && this.config && !this.pushing) {
			// back off to 2 s while HongMix is away, so a closed app isn't hammered
			const ms = this.failures >= 3 ? 2000 : this.config.interval || 250
			this.timer = setTimeout(() => this.poll(), ms)
		}
	}

	/** Alerts are only in HongMix's XML state (3.0.2+): read it now and then. HongMix without them is asked once a minute. */
	async pollAlerts(run) {
		if (!this.config || run !== this.alertRun) return
		const every = Number(this.config.alertsEvery ?? 2)
		if (!(every > 0)) return
		let wait = Math.max(1, every) * 1000
		if (this.state) {
			let alerts
			try {
				alerts = parseAlerts(await (await this.get('/api')).text())
				this.alertMisses = 0
				if (!alerts) wait = 60000
			} catch {
				alerts = ++this.alertMisses >= 3 ? null : this.alerts // better no answer than an old one
			}
			if (run !== this.alertRun) return
			if (!this.state) alerts = null // HongMix went away while this was asked
			if (JSON.stringify(alerts) !== JSON.stringify(this.alerts)) {
				this.alerts = alerts
				if (this.state) this.apply(this.state, null)
			}
		}
		this.alertTimer = setTimeout(() => this.pollAlerts(run), wait)
	}

	/** A new state (whole, or patched in place; `paths` = what the patch changed). */
	apply(state, paths) {
		const wasDown = !this.state
		if (this.alerts) state.alerts = this.alerts
		else delete state.alerts
		this.state = state
		if (wasDown) this.updateStatus(InstanceStatus.Ok)
		this.blink()
		const generated = stateVariables(state)
		const key = shapeKey(state)
		const vKey = stateVariablesKey(generated.defs)
		if (key !== this.shape || vKey !== this.varKey) {
			this.shape = key
			this.varKey = vKey
			this.rebuild(generated.defs)
		}
		// only the values that changed go to Companion
		const all = { ...generated.values, ...variableValues(state) }
		const changed = {}
		for (const [k, v] of Object.entries(all)) if (this.lastValues[k] !== v) changed[k] = v
		this.lastValues = all
		if (Object.keys(changed).length) this.setVariableValues(changed)
		// meters move 10 times a second: then only the feedbacks that can read them
		if (paths && onlyMeters(paths)) this.checkFeedbacks('state_value')
		else this.checkAllFeedbacks()
	}

	rebuild(generatedDefs = stateVariables(this.state).defs) {
		this.setActionDefinitions(actionDefinitions(this.state, this.send, this.call, (l, m) => this.log(l, m), () => this.state, this.hold))
		this.setFeedbackDefinitions(feedbackDefinitions(this))
		this.setVariableDefinitions({ ...generatedDefs, ...variableDefinitions(this.state) })
		const { structure, presets } = presetDefinitions(this.state)
		this.setPresetDefinitions(structure, presets)
	}
}
