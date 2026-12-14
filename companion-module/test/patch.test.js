import { test } from 'node:test'
import assert from 'node:assert/strict'
import { applyPatch, topFields } from '../src/patch.js'

test('patch: changed leaves, new list entries, removed tail', () => {
	const s = { program: 1, inputs: [{ number: 1, muted: false }, { number: 2, muted: false }, { number: 3 }] }
	applyPatch(s, { program: 2, 'inputs.1.muted': true })
	assert.equal(s.program, 2)
	assert.equal(s.inputs[1].muted, true)
	applyPatch(s, { 'inputs.3.number': 4, 'inputs.3.muted': true })
	assert.deepEqual(s.inputs[3], { number: 4, muted: true })
	applyPatch(s, { 'inputs.0.muted': null, 'inputs.3.number': null, 'inputs.3.muted': null })
	assert.equal(s.inputs.length, 3, 'tail removed')
	assert.deepEqual(s.inputs[0], { number: 1 }, 'entry 0 still there (only its field went)')
	applyPatch(s, { 'inputs.1.number': null, 'inputs.1.muted': null, 'inputs.2.number': null })
	assert.equal(s.inputs.length, 1, 'two removed from the end')
	const n = { a: [[1, 2], [3]] }
	applyPatch(n, { 'a.1.0': null })
	assert.deepEqual(n, { a: [[1, 2]] }, 'nested list entry removed')
})

test('patch: a list that empties, a field removed, nested objects created', () => {
	const s = { overlays: [{ channel: 1 }], talent: { message: 'x' } }
	applyPatch(s, { overlays: [], 'talent.message': null, 'videoCue.cues.0': 'Opener' })
	assert.deepEqual(s.overlays, [])
	assert.deepEqual(s.talent, {})
	assert.deepEqual(s.videoCue, { cues: ['Opener'] })
	applyPatch(s, { 'missing.deep': null })
	assert.equal(s.missing, undefined, 'removing what is not there creates nothing')
	assert.deepEqual(topFields({ 'inputs.2.muted': true, 'inputs.3.volume': 3, program: 1 }), ['inputs', 'program'])
})
