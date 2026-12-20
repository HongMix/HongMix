#!/usr/bin/env python3
"""3.0.2: Simple Delay on Replay A (Program) and B at the same time, or B playing an ordinary replay at 1x, while old footage is deleted.
  qc302_delay_ab.py <out-dir> <label> <clips,comma> a=<s> b=<s|play> [sec=300 codec=prores_lt gb=12]
Hidden QC copy, 1080p59.94, 4 CAMs, clips and Replay only. Three recordings start together: Program (Replay A), Replay B itself and
CAM 1 itself; every picture of A and B is compared with CAM 1's `delay` earlier. Right = every one within 1 picture of the set
time, always the same distance, nothing repeated, skipped or missing that CAM 1 did not."""
import collections, glob, json, os, re, shutil, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); A, PLAY = float(K["a"]), K["b"] == "play"; B = 20.0 if PLAY else float(K["b"]); SEC, GB, R, PER = float(K.get("sec", 300)), float(K.get("gb", 12)), 60000 / 1001, 120
sys.argv = ["x", "/tmp", "x", CLIPS[0], str(PER), "1080p5994", "5"]
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "qc302_delay_acc.py")).read().rsplit("\nmain()", 1)[0]; acc = {"__file__": __file__, "__name__": "acc"}; exec(compile(src, "qc302_delay_acc.py", "exec"), acc)
q, tlib, lag, api = acc["q"], acc["tlib"], acc["lag"], acc["api"]
OFF = next(c for _, c in lag.decode(CLIPS[0] + "")[:5] if c is not None) if K.get("off") is None else int(K["off"])
D = os.path.join(tlib.T, "delay-ab"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); folder = os.path.join(D, "replay")
assert shutil.disk_usage(os.path.expanduser("~")).free > 50e9, "Error: less than 50 GB free"
q.setlang(); q.project(D, CLIPS, 4, [True, not PLAY], [A, B], folder, max_gb=GB)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"; p["replay"].update(codec=K.get("codec", "prores_lt"), maxGB=GB, autoDelete=True)
assert all(x["kind"] in ("media", "replay") for x in p["inputs"]) and ".qc" in tlib.BUNDLE, "clips and Replay only, QC copy"
os.makedirs(os.path.join(D, "REC-B")); p["outputs"] = [dict(x, videoKbps=8000) for x in p["outputs"][:2]]; p["outputs"].append(dict(p["outputs"][1], name="REC-B", recordFolder=os.path.join(D, "REC-B"), source={"input": {"_0": q.U[5]}})); json.dump(p, open(S, "w"))
def used(): return sum(os.path.getsize(f) for f in glob.glob(os.path.join(folder, "**", "*.bin"), recursive=True) if os.path.exists(f))
size = []
if tlib.pid(): tlib.quit_app(); time.sleep(2)
try:
    assert tlib.launch(), "launch failed"
    time.sleep(3); [(api("LoopOn", input=f"Code{k + 1}"), api("AutoPauseOff", input=f"Code{k + 1}"), api("Play", input=f"Code{k + 1}")) for k in range(len(CLIPS))]
    api("ReplayStartRecording"); time.sleep(1); api("StartRecording"); t0 = time.time(); tlib.must_write({"REC-PGM": os.path.join(D, "REC-PGM"), "REC-B": os.path.join(D, "REC-B"), "Replay": folder})
    api("ReplayDelaySet", channel="A", value=str(A)); PLAY or api("ReplayDelaySet", channel="B", value=str(B)); time.sleep(max(0, max(A, B) + 5 - (time.time() - t0)))
    if PLAY: api("ReplaySelectChannelB"); api("ReplayJumpSeconds", value=str(-B)); time.sleep(.5); api("ReplayPlay")
    time.sleep(3); a = time.time() - t0; DS = q.dstate(); api("TestReplayTrace", value="start")
    while time.time() - t0 < a + SEC:
        try: size.append((time.time() - t0, used()))
        except OSError: pass
        time.sleep(.5)
    b = time.time() - t0 - 1; st = str(tlib.state()); r = q.hs.state()["render"]; api("TestReplayTrace", value=os.path.join(OUT, LABEL + "-trace.csv")); api("StopRecording"); time.sleep(4); alive = tlib.alive()
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
m = re.search(r'<replayDecks early="(\d+)" missing="(\d+)"', st); reads = [int(x) for x in m.groups()] if m else None; m = re.search(r"<encoderLoss[^>]*>", st); loss = {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0)) if int(v)} if m else None
G = {n: lag.grid(lag.decode(q.newest(D, n)), R) for n in ("REC-PGM", "REC-B", "REC-SRC")}; C = G["REC-SRC"]; at = collections.defaultdict(list); [at[c].append(i) for i, (_, c) in enumerate(C) if isinstance(c, int) and c != lag.LOST]
res = {"label": LABEL, "app": os.environ["HONGMIX_APP"], "args": K, "window_s": [round(a, 1), round(b, 1)], "drops": r.get("dropped"), "render_max_ms": r.get("maxMs"), "deck_early_missing": reads, "lost_counted": loss, "deletes_at": [round(y[0], 1) for x, y in zip(size, size[1:]) if y[1] < x[1] - 1e8], "most_gb": round(max(x for _, x in size) / 1e9, 1), "alive": alive, "lost_in_files": {n: sum(c == lag.LOST for _, c in g) for n, g in G.items()}, "source": acc["cadence"](C, a, b), "set_by_app": {k: (v.get("mode"), v.get("delay")) for k, v in DS.items()}}; bad = []
for n, d, play in (("A", A, False), ("B", B, PLAY)):
    P = G["REC-PGM" if n == "A" else "REC-B"]; i0, i1 = int(a * R), int(b * R)
    v = collections.Counter(i - j for i in range(i0, i1, 7) for j in at.get(P[i][1] if i < len(P) else None, ()) if 0 <= i - j < (max(A, B) + 10) * R); near = v.most_common(1)[0][0] if v else None      # how far behind CAM 1 it really is, in pictures
    x = lag.analyse(P, C, i0, i1, near or 0, base=0); x["set_s"] = d; x["measured_pictures"] = near; x["off_by_pictures"] = None if near is None or play else round(near - d * R, 2); x["black"] = sum(c is None for _, c in P[i0:i1]); res[n] = x
    res[n]["odd_at"] = [(round(P[i][0], 2), P[i][1] - P[i - 1][1]) for i in range(i0 + 1, min(i1, len(P))) if None not in (P[i][1], P[i - 1][1]) and lag.LOST not in (P[i][1], P[i - 1][1]) and P[i][1] - P[i - 1][1] != 1 and P[i][1] - P[i - 1][1] > -5000][:12]
    if near is None or list(x["hist"]) != [0] or x["unmatched"] or x["lost_by_recorder"] or x["added_repeats"] or x["added_skips"] or x["black"] or (not play and abs(near - d * R) > 1.5): bad.append(f"{n} picture")
left, right = acc["audio"](q.newest(D, "REC-PGM")); res["A"]["sync"] = y = acc["sync"]([(t, c if c in (None, lag.LOST) else c - OFF) for t, c in G["REC-PGM"]], right, a, b); c, s = acc["breaks"](left, a, b); res["A"].update(clicks=len(c), click_at=c[:8], silences=s)
if not y.get("beeps") or max(abs(y["min"]), abs(y["max"])) > 1000 / R + 1: bad.append("A sound against picture")
if not alive or tlib.crashes(): bad.append("crash / hang")
if r.get("dropped"): bad.append("render drops")
if loss: bad.append("pictures lost")
if len(res["deletes_at"]) < 2: bad.append("no deletes: not the test that was asked for")
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); print("FAIL" if bad else "PASS", LABEL, bad, {k: v for k, v in res.items() if k not in ("label", "args")}, flush=True)
shutil.rmtree(D, ignore_errors=True)
