import { InstanceBase, InstanceStatus, Regex } from '@companion-module/base'
import { actionDefinitions } from './actions.js'
import { feedbackDefinitions } from './feedbacks.js'
import { presetDefinitions } from './presets.js'
import { shapeKey, variableDefinitions, variableValues } from './state.js'
import { UpgradeScripts } from './upgrades.js'

export { UpgradeScripts }

export default class HongMixInstance extends InstanceBase {
	state = null
	shape = null
	timer = null
	failures = 0

	async init(config) {
		this.config = config
		this.rebuild()
		this.start()
	}

	async destroy() {
		clearTimeout(this.timer)
		this.config = null // a poll still in flight then schedules no new one
	}

	async configUpdated(config) {
		this.config = config
		this.state = null
		this.shape = null
		this.failures = 0
		clearTimeout(this.timer)
		this.start()
	}

	getConfigFields() {
		return [
			{ type: 'static-text', id: 'info', width: 12, label: 'HongMix',
				value: 'In HongMix: Settings › Network › Remote control on, allowed: "Devices on the network" ("Links only" blocks Companion). Use the IP of the HongMix Mac.' },
			{ type: 'textinput', id: 'host', label: 'HongMix IP', width: 8, default: '127.0.0.1', regex: Regex.IP },
			{ type: 'number', id: 'port', label: 'HTTP port', width: 4, default: 8088, min: 1, max: 65535 },
			{ type: 'secret-text', id: 'password', label: 'HTTP password (if set in HongMix)', width: 8, default: '' },
			{ type: 'number', id: 'interval', label: 'Refresh (ms)', width: 4, default: 250, min: 100, max: 5000 },
		]
	}

	base() {
		return `http://${this.config.host || '127.0.0.1'}:${this.config.port || 8088}`
	}

	headers() {
		const pw = this.config.password
		return pw ? { Authorization: 'Basic ' + Buffer.from(`companion:${pw}`).toString('base64') } : {}
	}

	async get(path) {
		const r = await fetch(this.base() + path, { headers: this.headers(), signal: AbortSignal.timeout(2000) })
		if (r.status === 401) throw new Error('Wrong password')
		if (!r.ok) throw new Error((await r.text()).trim() || `HTTP ${r.status}`) // HongMix puts the reason in the body
		return r
	}

	/** One API call; when HongMix refuses, its reason goes to the Companion log. */
	send = async (fn, { input, value } = {}) => {
		const q = new URLSearchParams({ Function: fn })
		if (input !== undefined && input !== '') q.set('Input', String(input))
		if (value !== undefined && value !== '') q.set('Value', String(value))
		try {
			await this.get('/api/?' + q)
		} catch (e) {
			this.log('warn', `${fn}: ${e.message}`)
		}
		this.poll(true) // show the result on the keys at once
	}

	start() {
		this.updateStatus(InstanceStatus.Connecting)
		this.poll()
	}

	async poll(once = false) {
		if (!once) clearTimeout(this.timer)
		try {
			const r = await this.get('/companion.json')
			const state = await r.json()
			if (this.failures > 0 || !this.state) this.updateStatus(InstanceStatus.Ok)
			this.failures = 0
			this.state = state
			const key = shapeKey(state)
			if (key !== this.shape) {
				this.shape = key
				this.rebuild()
			}
			this.setVariableValues(variableValues(state))
			this.checkAllFeedbacks()
		} catch (e) {
			this.failures++
			if (this.failures === 3) {
				// three misses in a row before the keys go grey, so one slow answer doesn't flash the deck
				this.updateStatus(InstanceStatus.ConnectionFailure, e.message)
				this.state = null
				this.checkAllFeedbacks()
			}
		}
		if (!once && this.config) {
			// back off to 2 s while HongMix is away, so a closed app isn't hammered
			const ms = this.failures >= 3 ? 2000 : this.config.interval || 250
			this.timer = setTimeout(() => this.poll(), ms)
		}
	}

	rebuild() {
		this.setActionDefinitions(actionDefinitions(this.state, this.send))
		this.setFeedbackDefinitions(feedbackDefinitions(this))
		this.setVariableDefinitions(variableDefinitions(this.state))
		const { structure, presets } = presetDefinitions(this.state)
		this.setPresetDefinitions(structure, presets)
	}
}

