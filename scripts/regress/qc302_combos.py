#!/usr/bin/env python3
"""3.0.2: the pairwise list of set-ups, one hidden run each.  qc302_combos.py <out-dir> <list.csv> <folder with <rate>-1..4.mov> [sec=35]
Results go to combos.csv; runs already there are skipped. A set-up that fails is run twice more."""
import csv, json, os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__)); OUT, LIST, CLIPS = sys.argv[1:4]; K = dict(x.split("=") for x in sys.argv[4:]); os.makedirs(OUT, exist_ok=True); F = os.path.join(OUT, "combos.csv")
REP = {"hevc65": "hevc:65", "hevc72": "hevc:72", "hevc80": "hevc:80", "h264_100": "h264:100000", "h264_60": "h264:60000", "proxy": "prores_proxy", "lt": "prores_lt"}
RATE = {"59.94": ("5994", "60000/1001"), "60": ("60", "60"), "50": ("50", "50"), "30": ("30", "30"), "29.97": ("2997", "30000/1001"), "25": ("25", "25")}
rows = list(csv.DictReader(open(LIST))); done = {(x["nr"], x["try"]): x["ok"] == "1" for x in csv.DictReader(open(F))} if os.path.exists(F) else {}
COL = ["nr", "try"] + list(rows[0]) + ["lost_replay", "lost_recording", "lost_multicorder", "lost_stream", "pgm_repeats", "pgm_skips", "render_drops", "cpu_avg", "gb_h", "load", "ok"]
if not os.path.exists(F): csv.writer(open(F, "w")).writerow(COL)
def run(i, x, n):
    if (str(i), str(n)) in done: return done[(str(i), str(n))]
    if subprocess.run(["bash", os.environ["S"] + "/hisapp.sh"], capture_output=True).returncode == 0: sys.exit("STOP: 승훈's HongMix is running")
    fid, fps = RATE[x["fps"]]; label = f"combo{i:02d}-{n}"; rc = 0 if x["replay"] == "off" else int(x["cams"])
    a = ["python3", HERE + "/qc302_encoders.py", OUT, label, ",".join(f"{CLIPS}/{fid}-{n}.mov" for n in (1, 2, 3, 4)), "-", "fmt=" + {"720p": "1280x720", "1080p": "1920x1080", "2160p": "3840x2160"}[x["size"]] + "@" + (fps if "/" in fps else fps + "/1"), "fps=" + fps, f"rcams={rc}", "rec=" + x["rec"], "codec=" + x["reccodec"], "stream=" + x["stream"], "iso=" + x["multicorder"], "isocodec=" + x["mccodec"].replace("-", "h264"), "ai=" + x["ai"], "delay=" + x["delay"], "sec=" + K.get("sec", "35"), "cut=10"] + (["rcodec=" + REP[x["replay"]]] if rc else [])
    o = subprocess.run(a, capture_output=True, text=True)
    try: d = json.load(open(os.path.join(OUT, label + ".json"))); L, p = d["lost_by"], d["pgm"]
    except (OSError, KeyError): print("ERROR", label, (o.stdout + o.stderr)[-300:], flush=True); csv.writer(open(F, "a")).writerow([i, n] + list(x.values()) + [""] * 10 + [0]); return False
    ok = not sum(L.values()) and not p["repeats"] and not p["skips"] and not d["render"]["dropped"] and d["alive"] and (p["frames"] > 500 or x["rec"] == "0") and d["files"] == int(x["rec"]) + int(x["stream"]) + int(x["multicorder"])
    csv.writer(open(F, "a")).writerow([i, n] + list(x.values()) + [L["replay"], L["recording"], L["multicorder"], L["stream"], *((p["repeats"], p["skips"]) if p["frames"] else ("not checked",) * 2), d["render"]["dropped"], round(sum(d["cpu"]) / max(1, len(d["cpu"]))), d["gb_per_hour"], d["load"], int(ok)])
    print("PASS" if ok else "FAIL", label, dict(x), L, "PGM", (p["repeats"], p["skips"]) if p["frames"] else "not checked", "drops", d["render"]["dropped"], flush=True); return ok
for i, x in enumerate(rows, 1):
    if not run(i, x, 1): run(i, x, 2); run(i, x, 3)
print("COMBOSDONE", flush=True)
