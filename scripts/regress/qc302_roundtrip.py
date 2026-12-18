#!/usr/bin/env python3
"""3.0.2 project round trip: projects saved by 3.0.1 (258) open in 3.0.2 and are saved again without losing
anything, and the 3.0.2 file still opens in 3.0.1. Hidden QC launches.
Projects: the regression project (record / RTMP / NDI), a replay project (CAMs, Replay A / B), and one with a
MultiLayout, a virtual copy, a Virtual PTZ and a title, all built by 3.0.1 through its API.
Check: every key path 3.0.1 wrote is still there with the same value after 3.0.2 saved it (new 3.0.2 keys allowed),
same inputs and outputs; then 3.0.1 opens the 3.0.2 file with the same inputs.
Usage: qc302_roundtrip.py <out dir> <3.0.1 app> <cam1.mp4> <cam2.mp4>"""
import json, os, subprocess, sys, time, uuid
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

OUT, OLD, C1, C2 = sys.argv[1:5]
NEW = tlib.APP
os.makedirs(OUT, exist_ok=True)
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_HIDDEN") == "1"
S = os.path.join(os.environ["HONGMIX_FAKE_HOME"], "Library/Application Support/HongMix/last-session.bmix")
import atexit
atexit.register(lambda: tlib.ours_only() and tlib.quit_app())


def use(app):
    tlib.APP, tlib.EXE = app, app + "/Contents/MacOS/HongMix"


def flat(o, p=""):
    if isinstance(o, dict):
        for k, v in o.items(): yield from flat(v, f"{p}/{k}")
    elif isinstance(o, list):
        for i, v in enumerate(o): yield from flat(v, f"{p}[{i}]")
    else:
        yield p, o


def cycle(app, setup=None):
    use(app); tlib.launch(); time.sleep(4)
    if setup: setup(); time.sleep(2)
    names = tlib.state()
    tlib.quit_app(); time.sleep(3)
    return json.load(open(S)), names


U = [str(uuid.uuid4()).upper() for _ in range(4)]
D = os.path.join(tlib.T, "rt"); os.makedirs(D, exist_ok=True)
projects = {
    "regress": {"version": 4, "formatID": "1080p30", "inputs": [], "outputs": [
        {"kind": "record", "name": "Regress REC", "recordFolder": D, "recordContainer": "mp4", "videoCodec": "h264", "videoKbps": 8000, "splitMinutes": 0},
        {"kind": "stream", "name": "Regress RTMP", "proto": "rtmp", "rtmpServer": "rtmp://127.0.0.1:1935/live", "streamKey": "test", "videoKbps": 4000},
        {"kind": "ndi", "name": "Regress NDI", "ndiName": "HongMix Regress", "bus": 1}]},
    "replay": {"version": 4, "formatID": "1080p30", "programIndex": 0, "inputs": [
        {"id": U[0], "kind": "media", "name": "CAM1", "url": C1, "loop": True},
        {"id": U[1], "kind": "media", "name": "CAM2", "url": C2, "loop": True},
        {"id": U[2], "kind": "replay", "name": "Replay A", "replayChannel": 0},
        {"id": U[3], "kind": "replay", "name": "Replay B", "replayChannel": 1}], "outputs": [],
        "replay": {"cameraIDs": [U[0], U[1], "", ""], "folder": D, "maxGB": 0, "autoDelete": True}},
}


def rich():
    api("AddInput", value="MultiLayout|ML"); time.sleep(1)
    api("CreateVirtualInput", input="1"); time.sleep(1)
    api("MultiLayoutBoxInput", input="3", value="1,1")
    api("VirtualPTZCreate", input="1", value="Wide,start=center"); time.sleep(1)
    api("AddInput", value="Title|Logo"); time.sleep(1)


projects["rich"] = projects["replay"]
res = []
for name, proj in (("regress", projects["regress"]), ("replay", projects["replay"]), ("rich", projects["rich"])):
    json.dump(proj, open(S, "w"))
    old, _ = cycle(OLD, rich if name == "rich" else None)          # 3.0.1 opens and saves it
    json.dump(old, open(os.path.join(OUT, f"{name}-301.bmix"), "w"), indent=1)
    new, _ = cycle(NEW)                                              # 3.0.2 opens and saves it
    json.dump(new, open(os.path.join(OUT, f"{name}-302.bmix"), "w"), indent=1)
    a, b = dict(flat(old)), dict(flat(new))
    lost = [k for k in a if k not in b]
    changed = [k for k in a if k in b and a[k] != b[k] and not isinstance(a[k], float)]
    changed += [k for k in a if k in b and isinstance(a[k], float) and isinstance(b[k], (int, float)) and abs(a[k] - b[k]) > 1e-6]
    back, _ = cycle(OLD)                                             # 3.0.1 opens the 3.0.2 file
    same = [i.get("name") for i in back.get("inputs", [])] == [i.get("name") for i in old.get("inputs", [])]
    ok = not lost and not changed and same and len(new.get("inputs", [])) == len(old.get("inputs", [])) \
         and len(new.get("outputs", [])) == len(old.get("outputs", []))
    res.append((name, ok, len(old.get("inputs", [])), len(old.get("outputs", [])), lost[:5], changed[:5], same))
    print(res[-1], flush=True)
use(NEW)
with open(os.path.join(OUT, "결과.md"), "w") as f:
    f.write("# 3.0.1 → 3.0.2 → 3.0.1 프로젝트 왕복\n\n| 프로젝트 | 결과 | 입력 | 출력 | 잃은 키 | 바뀐 값 | 3.0.1이 다시 엶 |\n|---|---|---|---|---|---|---|\n")
    for r in res:
        f.write(f"| {r[0]} | {'PASS' if r[1] else 'FAIL'} | {r[2]} | {r[3]} | {r[4] or '-'} | {r[5] or '-'} | {r[6]} |\n")
print("crashes", tlib.crashes())
