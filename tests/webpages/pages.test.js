// The web pages' own JavaScript (inside the Swift sources), run against a tiny fake page.
//   node --test tests/webpages/pages.test.js
import { test } from 'node:test'
import assert from 'node:assert/strict'
import vm from 'node:vm'
import { readFileSync } from 'node:fs'

const src = (f) => readFileSync(new URL(`../../Sources/App/Engine/${f}`, import.meta.url), 'utf8')
/** The lines from the one starting with `from` up to (not with) the one starting with `to`. */
function cut(text, from, to) {
	const a = text.indexOf('\n' + from), b = text.indexOf('\n' + to, a + 1)
	assert.ok(a >= 0 && b > a, `page script not found: ${from}`)
	return text.slice(a, b)
}
function page(extra = {}) {
	const els = {}
	const el = (id) => (els[id] ??= { value: '', textContent: '', style: {}, focus() {} })
	return { els, el, ctx: vm.createContext({ $: el, t: (k) => k, URLSearchParams, setTimeout, K: 'k', S: 's', ...extra }) }
}
const tick = () => new Promise((r) => setTimeout(r, 120))

test('mixer: two faders moved together both send their last value', async () => {
	const sent = []
	const { ctx } = page({ cmd: (p) => sent.push(`${p.id ?? p.b}=${p.v}`) })
	const script = src('AudioMixerRemote.swift')
	vm.runInContext(cut(script, 'const tq', 'function el('), ctx)
	for (const v of [10, 20]) {
		ctx.cmdT({ a: 'vol', id: 'one', v })
		ctx.cmdT({ a: 'busvol', b: 'M', v: v + 1 })
	}
	await tick()
	assert.deepEqual(sent.sort(), ['M=21', 'one=20'])
})

test('talent: the typed message stays when it could not be sent', async () => {
	let online = false
	const { el, ctx } = page({ draw() {}, fetch: async () => { if (!online) throw new Error('offline'); return { ok: true, json: async () => ({}) } } })
	const script = src('TalentRemote.swift')
	vm.runInContext(cut(script, 'function cmd(', 'function el('), ctx)
	vm.runInContext(cut(script, 'function add(', "$('ad').onclick"), ctx)
	el('nt').value = 'hello'
	ctx.add(false)
	await tick()
	assert.equal(el('nt').value, 'hello')
	online = true
	ctx.add(false)
	await tick()
	assert.equal(el('nt').value, '')
})

test('prompter: a failed save keeps the editor and its text', async () => {
	let answer = () => Promise.reject(new Error('offline'))
	const { el, ctx } = page({ fetch: () => answer(), poll() {}, needPin() {}, ver: 0 })
	const script = src('Prompter.swift')
	vm.runInContext(cut(script, 'let editing', '// the speed lever'), ctx)
	ctx.openEdit({ id: 'b1', name: 'n', text: 'long text' })
	for (const a of [answer, async () => ({ ok: false, status: 404 })]) {
		answer = a
		el('edok').onclick()
		await tick()
		assert.equal(el('ed').style.display, 'flex')
		assert.equal(el('edtext').value, 'long text')
		assert.equal(el('edhint').textContent, 'edfail')
	}
	answer = async () => ({ ok: true, status: 200 })
	el('edok').onclick()
	await tick()
	assert.equal(el('ed').style.display, 'none')
})
