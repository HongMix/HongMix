#!/usr/bin/env python3
"""2.9.5 input-grid scroll benchmark (tile thumbnail A/B, `tileLayerThumbs`).

Run against a HongMix that is already running a TEST project (never the operator's show):
    python3 scripts/stress/scroll_bench.py --inputs 40 --seconds 20
Adds video inputs (looping) until the project has --inputs inputs, then asks HongMix to scroll its input grid
up and down for --seconds (a 60 Hz triangle wave, no window brought forward) and prints:
main-thread latency p50/p95/p99/max, hitches (> 16.7 ms), render avg/max and dropped frames.
The hook only runs while `defaults … scrollBenchHook` is true; this script sets it and removes it again.
A/B: quit, `defaults write com.hongseunghoon.HongMix tileLayerThumbs -bool true|false`, start again, re-run.
"""
import argparse, json, os, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hongmix_stress as hs

class _Log:
    def write(self, kind, **kw): print(kind, kw.get("msg", ""), file=sys.stderr)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--inputs", type=int, default=40)
    ap.add_argument("--seconds", type=float, default=20)
    ap.add_argument("--mode", default="scroll", choices=["scroll", "idle", "cut"])
    a = ap.parse_args()
    ok, _ = hs.api()
    if not ok:
        sys.exit("HongMix API not reachable (is HongMix running with the web API on?)")
    hs.set_silent(True)
    try:
        run(a)
    finally:
        hs.set_silent(False)

def run(a):
    _, xml = hs.api()
    m = __import__("re").search(r'headphonesVolume="(\d+)"', xml)
    before = m.group(1) if m else "100"
    hs.api("SetHeadphonesVolume", value="0")     # no Program audio on the Mac's speakers (session only)
    try:
        bench(a)
    finally:
        hs.api("SetHeadphonesVolume", value=before)

def bench(a):
    have = len(hs.state()["inputs"])
    if have < a.inputs:
        media = hs.ensure_media(os.path.join(hs.ROOT, "build", "stress", "media"), _Log())
        clips = [media[n] for n in ("04_h264_1080p50_bars.mp4", "01_h264_1080p2997_stereo48k.mp4", "02_h264_720p5994.mp4")]
        for k in range(a.inputs - have):
            hs.api("AddInput", value=f"Video|{clips[k % len(clips)]}")
        time.sleep(5)
        for i in hs.state()["inputs"]:
            hs.api("LoopOn", input=i["title"]); hs.api("AutoPauseOff", input=i["title"]); hs.api("Play", input=i["title"])
        time.sleep(5)
    # where the app writes its result: its own $TMPDIR (same user, so the same folder as ours)
    result = os.path.join(tempfile.gettempdir(), "HongMix-scrollbench.json")
    if os.path.exists(result):
        os.remove(result)
    subprocess.run(["defaults", "write", hs.BUNDLE, "scrollBenchHook", "-bool", "true"], check=True)
    try:
        js = ('ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter'
              f'.postNotificationNameObjectUserInfoDeliverImmediately("com.hongseunghoon.HongMix.scrollBench", "{a.seconds}|{a.mode}", $(), true)')
        subprocess.run(["osascript", "-l", "JavaScript", "-e", js], check=True, capture_output=True)
        deadline = time.time() + a.seconds + 20
        while time.time() < deadline and not os.path.exists(result):
            time.sleep(0.5)
    finally:
        subprocess.run(["defaults", "delete", hs.BUNDLE, "scrollBenchHook"], capture_output=True)
    if not os.path.exists(result):
        sys.exit("no result (is the main window open with the input grid? see the HongMix log)")
    r = json.load(open(result))
    print(json.dumps(r, indent=2, sort_keys=True))

if __name__ == "__main__":
    main()
