#!/usr/bin/env python3
"""Audio underflow probe: set up the stress test project, then count audio underflows per input and per audio
output for N seconds (no switching). Prints a table; exit 1 when the total exceeds --max.
    python3 scripts/stress/audio_probe.py [--seconds 60] [--only ndi,srt,...] [--max 0]"""
import argparse, os, sys, time, types
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hongmix_stress as hs

ap = argparse.ArgumentParser()
ap.add_argument("--seconds", type=int, default=60)
ap.add_argument("--max", type=int, default=0)
ap.add_argument("--app", default=os.path.expanduser("~/hongmix/build/cli/HongMix.app"))
ap.add_argument("--light", action="store_true", help="only the file clips (no NDI / SRT / call / browser / streams)")
ap.add_argument("--srt-copy", action="store_true", help="SRT source = a ready file sent at real time (no live encode)")
ap.add_argument("--ndi-external", type=int, default=0, help="also receive N NDI sources from other senders")
ap.add_argument("--no-ndi", action="store_true", help="no NDI outputs / inputs")
ap.add_argument("--no-extras", action="store_true", help="keep SRT + NDI, drop browser / call / streams / MultiLayout / Video Cue")
a = ap.parse_args()
args = types.SimpleNamespace(profile="quick", seed=1, minutes=1, criteria=os.path.join(os.path.dirname(__file__), "criteria.json"),
                             app=a.app, interval=2.0, max_steps=1, keep=False, ndi_external=a.ndi_external)
r = hs.Runner(args)
if a.srt_copy:
    import subprocess
    def copy_srt():
        clip = os.path.join(hs.ROOT, "build", "stress", "media", "01_h264_1080p2997_stereo48k.mp4")
        err = open(os.path.join(r.dir, "srt-source.log"), "a")
        enc = subprocess.Popen([hs.FFMPEG, "-v", "error", "-stream_loop", "-1", "-re", "-i", clip, "-c", "copy", "-f", "mpegts", "-"],
                               stdout=subprocess.PIPE, stderr=err)
        snd = subprocess.Popen([hs.SLT, "-q", "file://con", f"srt://127.0.0.1:{hs.SRT_PORT}?mode=caller&latency=200"],
                               stdin=enc.stdout, stdout=subprocess.DEVNULL, stderr=err)
        enc.stdout.close(); r.srt_proc = (enc, snd)
    r.start_srt = copy_srt
if a.no_ndi:
    hs.NDI_COUNT = 0
if a.no_extras:
    r.add_everything_else = lambda: None
if a.light:
    r.add_everything_else = lambda: None
    r.start_srt = lambda: None
code = 2
try:
    r.preflight(); r.setup()
    time.sleep(10)
    s0 = hs.state()
    # sample every second: for each underflow, how late the sound had arrived (write gap) and, for NDI,
    # how long a video frame had held the receive thread and the gap between audio frames
    events, worst = [], {}
    prev = s0
    for _ in range(a.seconds):
        time.sleep(1)
        cur = hs.state()
        for n, st in cur["inputStats"].items():
            w = worst.setdefault(n, {"gap": 0.0, "vcb": 0.0, "agap": 0.0})
            w["gap"] = max(w["gap"], st.get("audioWriteMaxGapMs") or 0)
            w["vcb"] = max(w["vcb"], st.get("ndiVideoCallbackMaxMs") or 0)
            w["agap"] = max(w["agap"], st.get("ndiAudioGapMaxMs") or 0)
            du = (st.get("mixUnderflows") or 0) - (prev["inputStats"].get(n, {}).get("mixUnderflows") or 0)
            if du > 0:
                events.append((n, du, st.get("audioWriteMaxGapMs"), st.get("ndiVideoCallbackMaxMs"), st.get("ndiAudioGapMaxMs")))
        prev = cur
    s1 = prev
    names = {i["number"]: (i["title"], i.get("type")) for i in s1["inputs"]}
    total = 0
    print(f"{'input':48} {'type':10} {'mixUnderflows Δ':>16} {'shortReads Δ':>13} {'bufMs':>7}")
    for n, st in sorted(s1["inputStats"].items()):
        b = s0["inputStats"].get(n, {})
        du = (st.get("mixUnderflows") or 0) - (b.get("mixUnderflows") or 0)
        ds = (st.get("audioShortReads") or 0) - (b.get("audioShortReads") or 0)
        total += du
        t, k = names.get(n, ("?", "?"))
        print(f"{t[:48]:48} {k or '':10} {du:16} {ds:13} {st.get('audioBufferMs') or 0:7.1f}")
    for name, st in s1["audioOut"].items():
        du = (st.get("underflowCallbacks") or 0) - (s0["audioOut"].get(name, {}).get("underflowCallbacks") or 0)
        total += du
        print(f"[audio output] {name:34} {'':10} {du:16}   queued {st.get('queuedMs')} ms")
    print(f"TOTAL underflows in {a.seconds}s: {total}  render avg {s1['render']['avgMs']} ms")
    print("\nworst gaps per input (ms): write gap | NDI video callback | NDI audio-frame gap")
    for n, w in sorted(worst.items()):
        if w["gap"] or w["vcb"] or w["agap"]:
            print(f"  {names.get(n, ('?',))[0][:44]:44} {w['gap']:8.1f} {w['vcb']:8.1f} {w['agap']:8.1f}")
    print("\nunderflow moments: input, count, write gap ms, NDI video cb ms, NDI audio gap ms")
    for n, du, g, v, ag in events:
        print(f"  {names.get(n, ('?',))[0][:44]:44} {du:3} {g}  {v}  {ag}")
    code = 0 if total <= a.max else 1
finally:
    r.stop_sampling.set()
    r.cleanup(keep_files=False)
sys.exit(code)
