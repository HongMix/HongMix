// Alerts HongMix 3.0.2 only puts in its XML state (GET /api), not in /api/state or the push: frames lost,
// recordings that stopped, encoder load. main.js reads it every few seconds. Pure, tested in test/alerts.test.js.

const unescape = (s) =>
	s.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&')

const attributes = (tag) => {
	const a = {}
	for (const m of tag.matchAll(/([\w:-]+)="([^"]*)"/g)) a[m[1]] = unescape(m[2])
	return a
}
/** The attributes of the first <name …>, or null. */
const element = (xml, name) => {
	const m = xml.match(new RegExp(`<${name}(\\s[^>]*?)?/?>`))
	return m ? attributes(m[1] ?? '') : null
}
const number = (s) => (s === undefined || s === '' || Number.isNaN(Number(s)) ? null : Number(s))

/**
 * { frameLoss: { look: 'none' | 'losing' | 'past', total }, recordingDead, stops: [{ kind, name, why, gaveUp }], encoderLoad }
 * `encoderLoad`: % of what this Mac's encoder can do, null = not tested. null for HongMix before 3.0.2 (no such elements).
 */
export function parseAlerts(xml) {
	const text = String(xml ?? '')
	const loss = element(text, 'frameLossNotice')
	const stop = element(text, 'hmRecordingStop')
	if (!loss && !stop) return null
	const inside = text.match(/<hmRecordingStop[^>]*>(.*?)<\/hmRecordingStop>/s)?.[1] ?? ''
	return {
		frameLoss: { look: loss?.look ?? 'none', total: number(loss?.total) ?? 0 },
		recordingDead: stop?.rec === 'True',
		stops: [...inside.matchAll(/<item\s[^>]*>/g)].map((m) => {
			const a = attributes(m[0])
			return { kind: a.kind ?? '', name: a.name ?? '', why: a.why ?? 'unknown', gaveUp: a.gaveUp === 'True' }
		}),
		encoderLoad: number(element(text, 'encodeLoad')?.now),
	}
}
