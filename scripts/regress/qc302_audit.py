#!/usr/bin/env python3
"""3.0.2 whole-app audit, offscreen part: every SnapshotView hook (windows, sheets, panels) in KO and EN, plus the
3.0.2 additions (bottombar widths, ptzvirtual widths). Each shot is read by OCR:
  clipped text   a word ending in "…" / "..." that is not an app string ending in "…" (a truncated label)
  past the edge  text reaching the last 2 px of the picture
Hooks that open a real window (no file) are listed as "window" and left to the visible night part.
Runs hidden: launches the QC copy itself, one launch per language.
Usage: qc302_audit.py <out dir>   (env OCR_BIN)"""
import json, os, re, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

OUT = sys.argv[1]
OCR = os.environ["OCR_BIN"]
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
REPO = tlib.REPO
src = open(os.path.join(REPO, "Sources/App/UI/UISnapshots.swift")).read()
names = sorted(set(re.findall(r'"([a-z0-9:_-]+)"', " ".join(re.findall(r'case ("[a-z0-9:_-]+"(?:, "[a-z0-9:_-]+")*):', src)))))
names = [n for n in names if n not in ("done", "failed", "restoring", "latest", "lang-en", "lang-ko")]
names += ["bottombar-1280", "bottombar-1600", "ptzvirtual-680", "ptzvirtual-1000"]
en = json.load(open(os.path.join(REPO, "Resources/en.json")))
ellipsis_ok = {k.rstrip("…").rstrip(".").strip() for k in en if k.endswith("…")} | \
              {v.rstrip("…").rstrip(".").strip() for v in en.values() if isinstance(v, str) and v.endswith("…")}


def ocr(path):
    out = []
    for l in subprocess.run([OCR, path], capture_output=True, text=True).stdout.splitlines():
        if "\t" in l:
            b, t = l.split("\t", 1); x, y, w, h = map(float, b.split(",")); out.append((x, y, w, h, t.strip()))
    return out


def width(p):
    return int(subprocess.run(["sips", "-g", "pixelWidth", p], capture_output=True, text=True).stdout.split()[-1])


rows = []
for lang in ("ko", "en"):
    subprocess.run(["defaults", "write", B, "appLanguage", "-string", lang])
    subprocess.run(["defaults", "write", B, "AppleLanguages", "-array", lang])
    subprocess.run(["defaults", "write", B, "remoteGuestsEnabled", "-bool", "true"])
    tlib.launch(); time.sleep(4)
    api("VirtualPTZCreate", input="1", value="Wide,start=center"); time.sleep(1)
    for ch in ("A", "B"): api("ReplayDelayMode", value="on", channel=ch)   # replaymin = the delay decks at their minimum
    d = os.path.join(OUT, lang); os.makedirs(d, exist_ok=True)
    for n in names:
        p = os.path.join(d, n.replace(":", "-") + ".png")
        if os.path.exists(p): os.remove(p)
        s, t = api("SnapshotView", value=f"{n},{p}", timeout=30)
        for _ in range(24):
            if os.path.exists(p) and os.path.getsize(p) > 0: break
            time.sleep(0.25)
        if not os.path.exists(p):
            rows.append((lang, n, "window" if "window" in (t or "").lower() or s == 200 else "none", (t or "")[:60])); continue
        time.sleep(0.2)
        W = width(p)
        words = ocr(p)
        clipped = [w[4] for w in words if re.search(r"(…|\.\.\.)$", w[4])
                   and w[4].rstrip("…").rstrip(".").strip() not in ellipsis_ok
                   and not any(k.startswith(w[4].rstrip("…").rstrip(".").strip()) and k.endswith("…") for k in ellipsis_ok)]
        edge = [w[4] for w in words if w[0] + w[2] >= W - 2 or w[0] <= 1]
        rows.append((lang, n, "FAIL" if clipped or edge else "PASS", "; ".join(clipped[:4] + [f"edge: {e}" for e in edge[:3]])))
        print(rows[-1], flush=True)
    tlib.quit_app(); time.sleep(3)
for k in ("remoteGuestsEnabled",):
    subprocess.run(["defaults", "delete", B, k], capture_output=True)
subprocess.run(["defaults", "write", B, "appLanguage", "-string", "en"]); subprocess.run(["defaults", "write", B, "AppleLanguages", "-array", "en"])
with open(os.path.join(OUT, "결과.md"), "w") as f:
    f.write("# 3.0.2 전체 감사 — 오프스크린 KO/EN\n\n| 언어 | 화면 | 결과 | 메모 |\n|---|---|---|---|\n")
    for r in rows: f.write("| " + " | ".join(str(x).replace("|", "/") for x in r) + " |\n")
    fails = sum(1 for r in rows if r[2] == "FAIL")
    f.write(f"\nPASS {sum(1 for r in rows if r[2] == 'PASS')} · FAIL {fails} · 창(보이는 시험으로) {sum(1 for r in rows if r[2] in ('window', 'none'))}\n")
print("crashes", tlib.crashes())
