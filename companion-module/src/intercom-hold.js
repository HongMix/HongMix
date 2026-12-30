// Hold-to-talk for the phone intercom (HongMix 3.0.7+). While a key is down IntercomTalkHold goes out every second and
// HongMix closes the microphone 3 seconds after the last one, so a lost release, a crash here or a dead network cannot
// leave it open. The release itself (IntercomTalkOff) closes it at once.
const EVERY = 1000
const LONGEST = 5 * 60 * 1000 // a key whose release never came (Stream Deck unplugged while pressed)

export class TalkHold {
	/** `ask(fn, value)`: true = done, false = HongMix said no, null = not reached. */
	constructor(ask, { every = EVERY, longest = LONGEST } = {}) {
		Object.assign(this, { ask, every, longest, held: new Map() })
	}

	press(value) {
		const key = String(value).trim()
		if (!key || this.held.has(key)) return
		const h = { since: Date.now(), busy: null }
		const send = () => {
			if (this.held.get(key) !== h || h.busy) return
			if (Date.now() - h.since >= this.longest) return void this.release(key)
			h.busy = this.ask('IntercomTalkHold', key).then((ok) => {
				h.busy = null
				if (ok === false && this.held.get(key) === h) this.forget(key) // muted, no such number: the reason is in last_error
			})
		}
		this.held.set(key, h)
		h.timer = setInterval(send, this.every)
		send()
	}

	async release(value) {
		const key = String(value).trim()
		const h = this.forget(key)
		await this.ask('IntercomTalkOff', key)
		// a renewal still on its way could arrive after the release
		if (h?.busy) {
			await h.busy
			if (!this.held.has(key)) await this.ask('IntercomTalkOff', key)
		}
	}

	forget(key) {
		const h = this.held.get(key)
		if (h) clearInterval(h.timer)
		this.held.delete(key)
		return h
	}

	/** The connection ends: HongMix closes the keys by itself. */
	stop() {
		for (const key of [...this.held.keys()]) this.forget(key)
	}
}
