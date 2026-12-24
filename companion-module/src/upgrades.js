// Options that ready-made buttons before 0.7.0 left out. Companion 5 skips an action with a missing option, so those
// buttons did nothing: a placed one gets the value it always meant.
const LEFT_OUT = {
	vc_go: { player: 1 }, vc_stop: { player: 1 }, vc_next: { player: 1 }, vc_previous: { player: 1 }, vc_panic: { player: 1 }, vc_select: { player: 1 },
	vc_live: { player: 1 }, vc_cue_live: { player: 1 }, vc_cue_next: { player: 1 },
	ptz_track: { shot: '', zoom: '' },
}

/** Fills in what is missing; what the operator chose stays. */
export function fillLeftOut(_context, props) {
	const fill = (items, key) => (items ?? []).filter((x) => {
		let changed = false
		for (const [id, value] of Object.entries(LEFT_OUT[x[key]] ?? {})) {
			if (x.options[id] !== undefined && x.options[id]?.value !== undefined) continue
			x.options[id] = { isExpression: false, value }
			changed = true
		}
		return changed
	})
	return { updatedConfig: null, updatedActions: fill(props.actions, 'actionId'), updatedFeedbacks: fill(props.feedbacks, 'feedbackId') }
}

export const UpgradeScripts = [fillLeftOut]
