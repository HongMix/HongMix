#!/usr/bin/env python3
"""3.0.3: does the chosen sound stay with the picture? Two Replay sources: CAM 1 = a real USB camera that records the sound of input 2,
CAM 2 = a clip with its own sound. Channel A = Delay 10 s (first CAM 1, then CAM 2), channel B = Replay clips of both.
The clip has its frame number in the picture and noise as sound, so every moment of both can be read exactly.
  qc303_two_source_sound.py <out dir> <camera id> [camera format]        a hidden QC copy only"""
import json, os, re, shutil, statistics as st, subprocess, sys, time
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, CAM = sys.argv[1], sys.argv[2]; FMT = sys.argv[3] if len(sys.argv) > 3 else "1920x1080@30"; sys.argv = ["x", "lib"]
os.environ["HONGMIX_HIDDEN"] = "1"; os.makedirs(OUT, exist_ok=True)
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
N, SR, FPS = 24, 48000, 60000 / 1001
clip = os.path.join(OUT, "codenoise.mov"); D = os.path.join(OUT, "run"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); R = []
def rec(n, ok, d=""): R.append(bool(ok)); print("PASS" if ok else "FAIL", n, "|", d, flush=True)
good = lambda r: r[0] == 200 and "success" in str(r[1]).lower()
if not os.path.exists(clip):
    subprocess.run([q.FF, "-v", "error", "-y", "-f", "lavfi", "-i", "color=c=gray:s=24x1:r=60000/1001:d=240,format=gray,geq=lum='255*mod(floor(N/pow(2\\,23-X))\\,2)'",
        "-f", "lavfi", "-i", "anoisesrc=d=240:c=white:a=0.2:r=48000:seed=7", "-filter_complex", "[0:v]scale=1920:60:flags=neighbor,pad=1920:1080:0:0:color=0x404040,format=yuv420p[v]",
        "-map", "[v]", "-map", "1:a", "-ac", "2", "-c:v", "h264_videotoolbox", "-b:v", "8M", "-c:a", "pcm_s16le", clip], check=True)
q.setlang(); q.project(D, [clip], 2, [True, False], [10, 10], os.path.join(D, "replay"), max_gb=5, program_replay=False)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"
p["inputs"][0] = {"id": q.U[0], "kind": "camera", "name": "OSMO", "cameraID": CAM, "cameraFormat": FMT}
o = p["outputs"][0]
def out(n, i=None):
    os.makedirs(os.path.join(D, n), exist_ok=True); r = dict(o, name=n, recordFolder=os.path.join(D, n), videoKbps=8000)
    if i: r["source"] = {"input": {"_0": i}}
    return r
p["outputs"] = [out("PGM"), out("RA", q.U[4])]; p["replay"]["cameraAudio"] = [q.U[1], "", "", ""]
json.dump(p, open(S, "w"))
OLD = tlib.crashes()      # reports of earlier tests that kill the helper on purpose
fps1 = lambda: float((re.search(r'<inputStats number="1" [^>]*measuredFps="([\d.]+)"', tlib.state()) or [0, 0])[1])
try:
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"
    t = time.time()
    while fps1() < 20 and time.time() - t < 30: time.sleep(1)
    rec("the camera runs", fps1() > 20, f"{fps1()} pictures a second")
    api("LoopOn", input="Code2"); api("Play", input="Code2"); api("AudioAutoOff", input="Code2"); api("AudioOn", input="Code2"); api("ReplayACamera1")
    r = api("ReplayStartRecording"); rec("Replay records both sources", good(r), str(r[1])[:120]); time.sleep(14)
    api("StartRecording"); t0 = time.time(); at = lambda s: time.sleep(max(0, s - (time.time() - t0)))
    at(38); a = api("ReplayACamera2"); rec("Delay goes to CAM 2", good(a), str(a[1])[:100])
    at(56); api("CutDirect", input="Code2"); at(64); api("AudioOff", input="Code2"); pg = {}
    def clip_on_program(c, s):
        at(s); api("ReplaySelectChannelB"); api(f"ReplayBCamera{c}"); api("ReplayLive"); time.sleep(.3); a = api("ReplayMarkInOut", value="8"); time.sleep(.2)
        b = api("ReplayPlayLastEvent"); api("CutDirect", input="Replay B"); api("AudioOff", input="Code2"); pg[c] = time.time() - t0; rec(f"clip of CAM {c} on Program", good(a) and good(b), "")
    clip_on_program(2, 64); at(73); api("Play", input="Code2"); api("AudioOn", input="Code2");      # a clip pauses when it leaves Program
    api("CutDirect", input="OSMO"); clip_on_program(1, 83)
    at(93); api("StopRecording"); time.sleep(4)
    x = tlib.state(); m = re.search(r'<renderStats [^>]*dropped="(\d+)"[^>]*', x); rec("no Program picture dropped", m and m[1] == "0", m and m[0][:160])
    api("ReplayStopRecording"); time.sleep(1)
except Exception as e: rec("the run", False, f"{type(e).__name__}: {e}")
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
late = [c for c in tlib.crashes() if c not in OLD]; rec("no crash", not late, str(late))
def pcm(f): return np.frombuffer(subprocess.run([q.FF, "-v", "error", "-i", f, "-vn", "-af", "aresample=async=1:first_pts=0,pan=mono|c0=c0", "-ar", str(SR), "-f", "f32le", "-"], capture_output=True).stdout, np.float32)
def raw(f, vf, n): return np.frombuffer(subprocess.run([q.FF, "-v", "error", "-i", f, "-an", "-vf", vf, "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "gray", "-"], capture_output=True).stdout, np.uint8).reshape(-1, n)
def times(f): return np.array(sorted(float(l) for l in subprocess.run([q.FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time", "-of", "csv=p=0", f], capture_output=True, text=True).stdout.replace(",", "").split()))
ref = pcm(clip); L = 1 << 24; RF = np.fft.rfft(ref, L)
def where(a, t, n=SR // 2):
    """Clip time heard at file time t, and how clear the match is."""
    s = a[int(t * SR):int(t * SR) + n]
    if len(s) < n or np.abs(s).max() < 1e-4: return None, 0
    c = np.abs(np.fft.irfft(RF * np.conj(np.fft.rfft(s, L)), L)); k = int(c.argmax()); top = c[k]; c[max(0, k - 50):k + 50] = 0
    return (k / SR, top / c.max()) if top > 1.5 * c.max() else (None, top / c.max())
try:
    F = {n: q.newest(D, n) for n in ("PGM", "RA")}; T = {n: times(f) for n, f in F.items()}; A = {n: pcm(f) for n, f in F.items()}
    code = {n: (raw(f, "crop=1920:20:0:20,scale=24:1:flags=area", 24) > 128) @ (1 << np.arange(23, -1, -1)) for n, f in F.items()}
    small = {n: raw(f, "scale=120:68", 120 * 68).astype(np.float32) for n, f in F.items()}
    for n in F: d = np.diff(T[n]); rec(f"no picture missing: {n}", d.max() < 1.5 / FPS, f"{len(T[n])} pictures, longest step {d.max()*1000:.1f} ms")
    def sync(n, a, b):      # + = the sound comes early
        r = []
        for t in np.arange(a, b, 1.0):
            i = int(np.searchsorted(T[n], t)); w, _ = where(A[n], T[n][i])
            if w is not None: r.append(((w - T[n][i]) - (code[n][i] / FPS - T[n][i])) * 1000)
        return r
    def show(name, r, need, base=0):
        ok = len(r) >= need and max(abs(x - base) for x in r) <= 17
        rec(name, ok, f"{len(r)} places, median {st.median(r):+.1f} ms, {min(r):+.1f} to {max(r):+.1f}" if r else "no sound found"); return st.median(r) if r else 0
    base = show("reference: the clip itself on Program", sync("PGM", 57, 63), 5)
    show("Replay clip of CAM 2 on Program", sync("PGM", pg[2] + 1.5, pg[2] + 7), 4, base)
    show("Delay of CAM 2 (own sound)", sync("RA", 41, 64), 18, base)
    # camera: the picture's age and the sound's age against Program, where the camera and the clip's sound run live
    def ages(n, a, b, back, until=1e9):
        V, U_, C = [], [], []
        pn = {}
        for t in np.arange(a, b, 1.0):
            i = int(np.searchsorted(T[n], t)); w, _ = where(A[n], T[n][i])
            if w is None: continue
            j0, j1 = np.searchsorted(T["PGM"], T[n][i] - back), np.searchsorted(T["PGM"], min(until, T[n][i] + .2))
            e = np.mean([np.abs(small["PGM"][j0 + k:j1 + k - 8] - small[n][i + k]).mean(1) for k in range(0, 8, 2)], 0); k = int(e.argmin())
            far = np.abs(np.arange(len(e)) - k) > 15; C.append(float(e[far].min() / max(e[k], 1e-3))); V.append(float(T[n][i] - T["PGM"][j0 + k]))
            lv, _ = where(A["PGM"], T["PGM"][j0 + k]); U_.append(((w - lv) if lv is not None else 9) * 1000)
        return V, U_, C
    for name, n, a, b, back, until in (("Replay clip of CAM 1 on Program (camera + sound of input 2)", "PGM", pg[1] + 1.5, pg[1] + 7, 16, pg[1] - 1.5), ("Delay of CAM 1 (camera + sound of input 2)", "RA", 14, 36, 12, 1e9)):
        V, E, C = ages(n, a, b, back, until)
        if not V: rec(name, False, "no sound found"); continue
        # the camera gives 30 pictures a second: two places fit equally well (one 59.94 step more)
        rec(name, abs(st.median(E)) <= 34 and st.median(C) > 1.1, f"{len(E)} places, sound against picture: median {st.median(E):+.1f} ms, {min(E):+.1f} to {max(E):+.1f}; picture {st.median(V):.2f} s old; match clearness {st.median(C):.2f}")
except Exception as e:
    import traceback; traceback.print_exc(); rec("reading the files", False, f"{type(e).__name__}: {e}")
bad = R.count(False); print("ALL", len(R) - bad, "PASS", bad, "FAIL"); bad or shutil.rmtree(D, ignore_errors=True); sys.exit(bad > 0)
