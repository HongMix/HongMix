// The instance against a fake Companion base and a fake HongMix: the keys go grey on EVERY loss of HongMix.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { register } from 'node:module'

const base = `
export class InstanceBase { setActionDefinitions() {} setFeedbackDefinitions() {} setVariableDefinitions() {}
	setPresetDefinitions() {} setVariableValues() {} checkFeedbacks() {} checkAllFeedbacks() {} updateStatus() {} log() {} }
export const InstanceStatus = { Ok: 'ok', Connecting: 'connecting', ConnectionFailure: 'failure' }
export const Regex = {}
export const combineRgb = (r, g, b) => (r << 16) + (g << 8) + b`
const hook = `export const resolve = (s, c, next) => s === '@companion-module/base'
	? { url: 'data:text/javascript,' + encodeURIComponent(${JSON.stringify(base)}), shortCircuit: true } : next(s, c)`
register('data:text/javascript,' + encodeURIComponent(hook))
const { default: HongMixInstance } = await import('../src/main.js')

test('HongMix lost twice (push came back in between): no stale tally either time', async () => {
	const m = new HongMixInstance()
	m.config = { interval: 100000 }
	let up = false
	m.get = async () => {
		if (!up) throw new Error('HongMix not reachable')
		return { json: async () => ({ inputs: [] }) }
	}
	m.apply = (state) => (m.state = state) // only what is kept matters here
	const loseIt = async () => {
		m.pushing = false
		for (let i = 0; i < 3; i++) await m.poll()
		clearTimeout(m.timer)
	}
	for (const round of [1, 2]) {
		up = true
		m.onPush(JSON.stringify({ state: { inputs: [] } }))
		assert.ok(m.state, `round ${round}: connected`)
		up = false
		await loseIt()
		assert.equal(m.state, null, `round ${round}: keys grey after the loss`)
	}
})
