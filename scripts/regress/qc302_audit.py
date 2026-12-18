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


def top_cut(w):
    """Top edge: OCR boxes of an icon + label overshoot by a few px (y −5 on a 53 px box at a toolbar); a word is cut
    only when a real part of it (over a quarter of its height) lies above the picture, or it sits flush at y ≤ 1 with
    a small box (text actually starting at the edge)."""
    return (w[1] < 0 and -w[1] > w[3] / 4) or (0 <= w[1] <= 1)


def judge(words, W, H=0):
    """clipped = ends in … / ... and is not (close to) an app string ending in …; edge = a real word (2+ letters)
    touching the picture's edge. OCR noise (an icon read as a letter, "eait" for "edit") is matched fuzzily."""
    import difflib
    def base(t): return t.rstrip("…").rstrip(".").strip()
    def known(t):
        b = base(t)
        if b in ellipsis_ok or any(k.startswith(b) for k in ellipsis_ok): return True
        tail = b.split(" ", 1)[1] if " " in b and not b.split(" ", 1)[0].isascii() else b   # "트 Bulk…": icon glyph
        return any(difflib.SequenceMatcher(None, tail.lower(), k.lower()).ratio() >= 0.8 for k in ellipsis_ok)
    clipped = [w[4] for w in words if re.search(r"(…|\.\.\.)$", w[4]) and not known(w[4])]
    edge = [w[4] for w in words if (w[0] + w[2] >= W - 2 or w[0] <= 1 or (H and (top_cut(w) or w[1] + w[3] >= H - 2)))
            and sum(c.isalnum() for c in w[4]) >= 2]
    return clipped, edge


def height(p):
    return int(subprocess.run(["sips", "-g", "pixelHeight", p], capture_output=True, text=True).stdout.split()[-1])


def width(p):
    return int(subprocess.run(["sips", "-g", "pixelWidth", p], capture_output=True, text=True).stdout.split()[-1])


if len(sys.argv) > 2 and sys.argv[2] == "--recheck":      # judge the pictures already taken (no app)
    rows = []
    for lang in ("ko", "en"):
        for f in sorted(os.listdir(os.path.join(OUT, lang))):
            if f.endswith(".png"):
                p = os.path.join(OUT, lang, f); c, e = judge(ocr(p), width(p), height(p))
                if c or e: print("FAIL", lang, f, c, e)
                rows.append((lang, f, not (c or e)))
    print(f"recheck: {sum(r[2] for r in rows)}/{len(rows)} PASS"); sys.exit(0)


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
        clipped, edge = judge(words, W, height(p))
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
