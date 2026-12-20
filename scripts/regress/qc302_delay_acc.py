#!/usr/bin/env python3
"""3.0.2 Simple Delay accuracy, every frame (qc302_lag.py) and every beep. Hidden QC copy only.
  qc302_delay_acc.py <out-dir> <label> <clip.mov> <clip per> <formatID> <delay s,delay s,…> [seconds per delay=20]
One launch: Replay A on Program, recording PGM and CAM 1 itself; each delay is held for that long once it is reached.
Per delay: lag histogram, repeats / skips the delay added, longest freeze, black frames, sound against picture (ms),
sound breaks; and from the in-app trace how far before Program's pick each picture was handed over."""
import collections, json, math, os, shutil, struct, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIP, PER, FMT, DELAYS = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5], [float(x) for x in sys.argv[6].split(",")]
HOLD = float(sys.argv[7]) if len(sys.argv) > 7 else 20
sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
CLOCK = os.environ.get("ACC_CLOCK", ""); REF = float(os.environ.get("ACC_REF", "0"))      # seconds of the clip itself on Program first (no delay): the reference
RATE = {"1080p25": 25.0, "1080p2997": 30000 / 1001, "1080p30": 30.0, "1080p50": 50.0, "1080p5994": 60000 / 1001, "1080p60": 60.0}[FMT]


def audio(path):
    """(left, right) 48 kHz floats of a recording."""
    raw = subprocess.run([lag.FF, "-v", "error", "-i", path, "-map", "0:a", "-ac", "2", "-ar", "48000", "-f", "s16le", "-"], capture_output=True).stdout
    import array
    a = array.array("h"); a.frombytes(raw[:len(raw) // 4 * 4])
    return a[0::2], a[1::2]


def beeps(right, a, b):
    """Onset times (s) of the 1 kHz bursts between a and b."""
    out, quiet, i, end = [], 0, int(a * 48000), min(len(right), int(b * 48000))
    while i < end:
        if abs(right[i]) > 2500:
            if quiet > 4800: out.append(i / 48000)
            quiet = 0
        else: quiet += 1
        i += 1
    return out


def breaks(left, a, b):
    """Breaks in the 440 Hz sine: where x[n] − 2cos(w)x[n−1] + x[n−2] jumps (clicks), and silent spans ≥ 2 ms."""
    w = 2 * math.cos(2 * math.pi * 440 / 48000); i0, i1 = int(a * 48000) + 2, min(len(left), int(b * 48000))
    clicks, last, sil, silent = [], -10000, 0, 0
    for i in range(i0, i1):
        if abs(left[i]) < 20: sil += 1
        else:
            if sil >= 96: silent += 1
            sil = 0
        if abs(left[i] - w * left[i - 1] + left[i - 2]) > 400 and i - last > 480:
            clicks.append(round(i / 48000, 3)); last = i
    return clicks, silent


SRCFPS = eval(subprocess.run([q.FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=r_frame_rate", "-of", "csv=p=0", CLIP], capture_output=True, text=True).stdout.strip().strip(","))


def sync(frames, right, a, b):
    """Sound − picture in ms at every beep (+ = sound late): the first frame whose number is a multiple of PER."""
    marks = [(t, c) for k, (t, c) in enumerate(frames) if a <= t < b and c is not None and c != lag.LOST and c % PER == 0 and frames[k - 1][1] != lag.LOST and (k == 0 or frames[k - 1][1] != c)]
    d = []; clip = []
    for t in beeps(right, a - 0.5, b + 0.5):
        n = min(marks, key=lambda m: abs(m[0] - t), default=None)
        if n is not None and abs(n[0] - t) < 0.45: d.append((t - n[0]) * 1000); clip.append((t - n[1] / SRCFPS, n[0] - n[1] / SRCFPS))
    if not d: return {"beeps": 0}
    e = sorted(d); r = {"beeps": len(d), "median_ms": round(e[len(e) // 2], 1), "min": round(e[0], 1), "max": round(e[-1], 1)}
    # against the clip's own timeline: how far the sound moved in the window, and how far the picture did
    r["sound_moved_ms"] = round((max(x for x, _ in clip) - min(x for x, _ in clip)) * 1000, 1)
    r["picture_moved_ms"] = round((max(y for _, y in clip) - min(y for _, y in clip)) * 1000, 1)
    return r


def cadence(F, a, b):
    """Repeated / skipped source frames per minute in [a, b) s, and what the two rates alone must give."""
    n = rep = skip = run = best = 0
    for (t0, x), (t1, y) in zip(F, F[1:]):
        if not a <= t0 < b or None in (x, y) or lag.LOST in (x, y) or y < x: continue
        n += 1; rep += y == x; skip += max(0, y - x - 1); run = run + 1 if y == x else 0; best = max(best, run)
    m = max(1e-9, n / RATE / 60)
    return {"frames": n, "repeats": rep, "skips": skip, "repeats_min": round(rep / m, 1), "skips_min": round(skip / m, 1),
            "expected_repeats_min": round(max(0, RATE - SRCFPS) * 60, 1), "expected_skips_min": round(max(0, SRCFPS - RATE) * 60, 1), "longest_freeze_frames": best}


def main():
    D = os.path.join(tlib.T, "delay-acc"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
    q.setlang(); q.project(D, [CLIP], 1, [True, False], [DELAYS[0], 600], os.path.join(D, "replay"))
    S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix")
    p = json.load(open(S)); p["formatID"] = FMT
    for o in p["outputs"]: o["videoKbps"] = 4000
    json.dump(p, open(S, "w"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"
    time.sleep(3); api("LoopOn", input="Code1"); api("AutoPauseOff", input="Code1"); CLOCK and print("clip clock", str(api("TestClipClock", value=CLOCK))[:60]); api("Play", input="Code1"); time.sleep(1)      # ACC_CLOCK=1,0,0: the clip changes right at the tick and is left there
    api("ReplayStartRecording"); t00 = time.time()
    time.sleep(1); api("StartRecording"); t0 = time.time(); wins = []; ref = None
    if REF: api("CutDirect", input="1"); time.sleep(1); ra = time.time() - t0; time.sleep(REF); ref = (ra, time.time() - t0 - 0.4); api("CutDirect", input="2")
    for d in DELAYS:
        api("ReplayDelaySet", channel="A", value=str(d))
        time.sleep(max(0, d + 3 - (time.time() - t0)))     # the delayed picture must lie inside the source recording
        time.sleep(1.5); a = time.time() - t0
        if d == DELAYS[0]: api("TestReplayTrace", value="start"); tr0 = time.time() - t0
        time.sleep(HOLD); wins.append((d, a, time.time() - t0 - 0.4))
    api("TestReplayTrace", value=os.path.join(OUT, LABEL + "-trace.csv"))        # every window: a lone late hand-over shows
    r = json.dumps(q.hs.state().get("render", {})); api("StopRecording"); time.sleep(3)
    alive = tlib.alive(); tlib.quit_app(); time.sleep(1)
    pg, sr = q.newest(D, "REC-PGM"), q.newest(D, "REC-SRC")
    P, Q = lag.grid(lag.decode(pg), RATE), lag.grid(lag.decode(sr), RATE); L, R = audio(pg)
    res = {"label": LABEL, "clip": os.path.basename(CLIP), "format": FMT, "load": round(os.getloadavg()[0], 1), "render": r,
           "ok_run": alive and not tlib.crashes(), "delays": [],
           "output_fps_measured": round((len(P) - 2) / (P[-1][0] - P[1][0]), 4), "output_fps_set": round(RATE, 4), "clip_fps": round(SRCFPS, 4)}
    if ref: res["program_reference"] = cadence(P, *ref)
    res["source_whole_run"] = cadence(Q, 2, Q[-1][0] - 1)
    f = os.path.join(OUT, LABEL + "-trace.csv")
    if os.path.exists(f):
        ev = [(k, float(t), int(v)) for k, t, v in (x.split(",") for x in open(f).read().split())]
        picks = [t for k, t, _ in ev if k == "pick"]; import bisect
        margin = []; near = []
        for k, t, _ in ev:
            if k != "show": continue
            j = bisect.bisect_right(picks, t)
            if j < len(picks):
                margin.append((picks[j] - t) * 1000)
                if margin[-1] < 4: near.append((round(t - ev[0][1] + tr0, 2), round(margin[-1], 2)))
        margin.sort(); hooks = [t for k, t, _ in ev if k == "hook"]
        res["late_hand_overs"] = near[:40]          # [(second, ms before the pick)]
        res["late_render_ticks"] = [(round(y - ev[0][1] + tr0, 2), round((y - x) * 1000, 1)) for x, y in zip(picks, picks[1:]) if (y - x) * RATE > 1.3][:40]
        res["late_hooks_ms"] = [(round(min(h for h in hooks if h >= x) - ev[0][1] + tr0, 2), round((y - x) * 1000, 1)) for x, y in zip(picks[:-1], [hooks[min(bisect.bisect_left(hooks, p), len(hooks) - 1)] for p in picks[:-1]]) if (y - x) * RATE > 0.6][:40] if len(picks) < 5000 else None
        shown = [v for k, _, v in ev if k == "show"]
        res["player"] = {"same_frame_twice": sum(1 for x, y in zip(shown, shown[1:]) if y == x), "frame_jumped": sum(1 for x, y in zip(shown, shown[1:]) if y - x > 1)}
        cs, late, n = None, 0, 0                    # source frames that arrived between the tick start and Replay's turn
        for k, _, v in ev:
            if k == "camStart": cs = v
            elif k == "camHook" and cs is not None: late += v != cs; n += 1
        res["camera_frame_arrived_mid_tick"] = f"{late} of {n} ticks"
        if margin: res["handed_over_before_pick_ms"] = {"min": round(margin[0], 2), "median": round(margin[len(margin) // 2], 2), "max": round(margin[-1], 2), "period": round(1000 / RATE, 2)}
    E = []      # (second, ms from the clip's nearest picture change to the pick, how many pictures it went on): needs camAge
    if os.path.exists(f):
        cs = None; per = 1000 / SRCFPS
        for k, t, v in ev:
            if k == "camStart": step, cs = (v - cs if cs is not None else 1), v
            elif k == "camAge" and cs is not None and v >= 0: E.append((t - ev[0][1] + tr0, min(v / 1000, abs(per - v / 1000)), step))
    for d, a, b in wins:
        x = lag.analyse(P, Q, int(a * RATE), int(b * RATE), round(d * RATE))
        x.update(repeat_at=[round(i / RATE, 2) for i in range(int(a * RATE) + 1, min(int(b * RATE), len(P))) if P[i][1] == P[i - 1][1] and i - 1 - round(d * RATE) >= 0 and Q[i - round(d * RATE) - x.get("base_lag", 0)][1] != Q[i - 1 - round(d * RATE) - x.get("base_lag", 0)][1]][:12], delay=d, from_s=round(a, 1), black=sum(1 for t, c in P if a <= t < b and c is None), sync=sync(P, R, a, b))
        c, s = breaks(L, a, b); x.update(clicks=len(c), click_at=c[:6], silences=s); res["delays"].append(x)
        if E:
            w = [e for e in E if a <= e[0] < b]; m = sorted(y for _, y, _ in w)
            x["edge_ms"] = {"min": round(m[0], 2), "median": round(m[len(m) // 2], 2), "under_2ms": sum(y < 2 for y in m), "picks": len(m), "clip_repeated_or_skipped": [(round(t, 2), round(y, 2), n) for t, y, n in w if n != 1][:12],
                            "nearest_around_added_repeats": [(r, *(round(min((y for t, y, _ in E if abs(t - r + back) < .3), default=-1), 2) for back in (0, d))) for r in x["repeat_at"]]}      # on air then, and when CAM 1 took that picture
    json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1)
    # one line: verdicts are for the delay itself (added to what the source did) and, apart, for the source's own cadence
    bad = []
    for x in res["delays"]:
        y = x["sync"]
        if list(x.get("hist", {})) != [0] or x["unmatched"] or x["added_repeats"] or x["added_skips"] or x["black"]: bad.append(f"{x['delay']:g}s picture {x.get('hist')} +{x.get('added_repeats')}/-{x.get('added_skips')} unm {x['unmatched']}")
        if x["clicks"] or x["silences"] or y.get("sound_moved_ms", 0) > 0.3 + y.get("picture_moved_ms", 0) or abs(y.get("median_ms", 0)) > 1000 / min(RATE, SRCFPS) + 1: bad.append(f"{x['delay']:g}s sound {y} clicks {x['clicks']} silences {x['silences']}")
    c = res.get("program_reference") or res["source_whole_run"]; w = res["source_whole_run"]
    extra = [round(k["repeats_min"] - k["expected_repeats_min"], 1) for k in (c, w)]
    if abs(res["output_fps_measured"] - RATE) > 0.01: bad.append(f"output {res['output_fps_measured']} fps, set {RATE:.3f}")
    if not res["ok_run"]: bad.append("crash / hang")
    lost = sum(x.get("lost_by_recorder", 0) for x in res["delays"])
    print(("FAIL " if bad else "PASS ") + LABEL, f"{SRCFPS:.2f}->{RATE:.2f}", "delays", [f"{x['delay']:g}s lag{x.get('base_lag')} av{x['sync'].get('median_ms')}" for x in res["delays"]], "edge", [x.get("edge_ms") for x in res["delays"]],
          "SOURCE", "SMOOTH" if max(extra) < 1 else "JUDDER", f"pgm {c['repeats_min']}/{c['skips_min']} per min, whole run {w['repeats_min']}/{w['skips_min']}, forced {w['expected_repeats_min']}/{w['expected_skips_min']}",
          f"lost {lost} load {res['load']}", *bad, flush=True)


main()
