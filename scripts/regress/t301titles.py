"""3.0.1 H Titles in the real app: every import format through the same path as a drop on the H Title Desk
(test hook TitleImportTest), its import report (SnapshotView titleimportreport:<file>), the new title on air
(overlay, Program snapshot not empty) and a data link on an .htitle (Name / Role follow the rows).
Runs against an already running TEST build (see run_all.py for the setup); never starts or quits it.

  python3 scripts/regress/t301titles.py <folder with the test files> [ko|en]
Files expected (made by tests/titlemedia/run.sh + scripts in the QC notes): bar.png, dummy-lower.psd,
dummy-event.ai, dummy-event.pdf, dummy-lottie.json, anim.lottie, dummy-lowerthird-alpha.mov, noalpha.mp4,
dummy-sequence/, logo-test.gtzip, dummy.mogrt, lower.htitle/, x.eps
"""
import json, os, sys, time, struct, zlib
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import tlib
from tlib import api, rec

A = "H Titles (3.0.1)"
F = sys.argv[1]
LANG = sys.argv[2] if len(sys.argv) > 2 else "ko"
OUT = os.path.join(tlib.T, "titles-" + LANG)
os.makedirs(OUT, exist_ok=True)

# file, must import, min editable fields (text), a word the report must carry (lower case, any language)
CASES = [
    ("bar.png", True, 0), ("dummy-lower.psd", True, 1), ("dummy-event.ai", True, 1), ("dummy-event.pdf", True, 1),
    ("dummy-lottie.json", True, 0), ("anim.lottie", True, 0), ("dummy-lowerthird-alpha.mov", True, 1),
    ("noalpha.mp4", True, 0), ("dummy-sequence", True, 0), ("logo-test.gtzip", True, 0), ("dummy.mogrt", True, 1),
    ("lower.htitle", True, 2), ("x.eps", False, 0),
]


def wait_json(path, timeout=40):
    t0 = time.time()
    while time.time() - t0 < timeout:
        if os.path.exists(path):
            try: return json.load(open(path))
            except Exception: pass
        time.sleep(0.3)
    return None


def wait_file(path, timeout=10):
    t0 = time.time()
    while time.time() - t0 < timeout:
        if os.path.exists(path) and os.path.getsize(path) > 0: time.sleep(0.2); return True
        time.sleep(0.2)
    return False


def png_nonblack(path, x0=0.0, y0=0.0, x1=1.0, y1=1.0):
    """Share of pixels in the box that aren't (near) black — tiny PNG reader (8-bit RGB/RGBA, non-interlaced)."""
    d = open(path, "rb").read()
    i, idat, w = 8, b"", 0
    while i < len(d):
        n, t = struct.unpack(">I4s", d[i:i + 8]); c = d[i + 8:i + 8 + n]; i += 12 + n
        if t == b"IHDR": w, h, bd, ct = struct.unpack(">IIBB", c[:10])
        elif t == b"IDAT": idat += c
    bpp = 4 if ct == 6 else 3
    raw = zlib.decompress(idat); stride = w * bpp
    rows, prev, p = [], bytearray(stride), 0
    for _ in range(h):
        f = raw[p]; line = bytearray(raw[p + 1:p + 1 + stride]); p += 1 + stride
        for k in range(stride):
            a = line[k - bpp] if k >= bpp else 0; b = prev[k]; cc = prev[k - bpp] if k >= bpp else 0
            if f == 1: line[k] = (line[k] + a) & 255
            elif f == 2: line[k] = (line[k] + b) & 255
            elif f == 3: line[k] = (line[k] + (a + b) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(b - cc), abs(a - cc), abs(a + b - 2 * cc)
                line[k] = (line[k] + (a if pa <= pb and pa <= pc else b if pb <= pc else cc)) & 255
        rows.append(line); prev = line
    hit = tot = 0
    for y in range(int(h * y0), int(h * y1), 4):
        r = rows[y]
        for x in range(int(w * x0), int(w * x1), 4):
            tot += 1
            if r[x * bpp] + r[x * bpp + 1] + r[x * bpp + 2] > 60: hit += 1
    return hit / max(1, tot)


def main():
    api("SetLanguage", value=LANG); time.sleep(1)
    made = {}
    for name, must, min_text in CASES:
        src = os.path.join(F, name)
        out = os.path.join(OUT, name + ".json")
        if os.path.exists(out): os.remove(out)
        s, t = api("TitleImportTest", value=src, selectedName=out)
        j = wait_json(out)
        if j is None:
            rec(A, f"import {name}", False, f"no result ({s} {t[:80]})"); continue
        kinds = j.get("kinds", [])
        if must:
            ok = j.get("ok") and j.get("input") and kinds.count("text") >= min_text
            rec(A, f"import {name}", bool(ok), f"input {j.get('input')} · {len(kinds)} layers {sorted(set(kinds))} · "
                f"{len(j.get('notes', []))} notes")
            if ok: made[name] = j["input"]
        else:
            rec(A, f"import {name} refused with a hint", not j.get("ok") and "PDF" in j.get("error", ""), j.get("error", "")[:120])
        # import report, offscreen (same sheet as a drop shows)
        shot = os.path.join(OUT, "report-" + name + ".png")
        if os.path.exists(shot): os.remove(shot)
        s, t = api("SnapshotView", value=f"titleimportreport:{src},{shot}")
        if must:
            rec(A, f"report {name}", wait_file(shot), t[:80])
    # crash check after every format
    rec(A, "alive after all imports", tlib.alive(), f"crashes {tlib.crashes()}")

    # on air: each new title as overlay 1, Program not empty where the title draws
    for name in ("dummy-lowerthird-alpha.mov", "dummy-lottie.json", "dummy-lower.psd", "lower.htitle", "dummy-sequence"):
        n = made.get(name)
        if not n: continue
        api("OverlayInput1In", input=str(n)); time.sleep(2.0)
        p = os.path.join(OUT, f"program-{name}.png")
        if os.path.exists(p): os.remove(p)
        api("Snapshot", value=p); ok = wait_file(p)
        share = png_nonblack(p) if ok else 0
        rec(A, f"on air {name}", ok and share > 0.01, f"{share:.1%} of Program drawn")
        api("OverlayInput1Out"); time.sleep(1.2)

    # data link: .htitle Name / Role follow a CSV
    n = made.get("lower.htitle")
    if n:
        csv = os.path.join(OUT, "people.csv")
        open(csv, "w").write("Name,Role\nHONG GILDONG,Reporter\nKIM CHEOLSU,Anchor\nLEE YOUNGHEE,Producer\n")
        api("DataSourceRemove", value="QC People")
        api("DataSourceAdd", value=f"QC People,{csv}"); time.sleep(2)
        dump = os.path.join(OUT, "fields.json")
        if os.path.exists(dump): os.remove(dump)
        api("TitleDump", input=str(n), value=dump); wait_file(dump)
        ids = [x["id"] for x in json.load(open(dump)) if x["kind"] == "text"]
        name_id = next((i for i in ids if i.lower().startswith("name")), None)
        role_id = next((i for i in ids if i.lower().startswith("role")), None)
        rec(A, "htitle text fields Name/Role", bool(name_id and role_id), ids)
        if name_id and role_id:
            s1, t1 = api("TitleBindField", input=str(n), selectedName=name_id, value="QC People,Name")
            s2, t2 = api("TitleBindField", input=str(n), selectedName=role_id, value="QC People,Role")
            def texts():
                if os.path.exists(dump): os.remove(dump)
                api("TitleDump", input=str(n), value=dump); wait_file(dump)
                d = {x["id"]: x["text"] for x in json.load(open(dump))}
                return d.get(name_id), d.get(role_id)
            api("TitleSetRow", input=str(n), value="2"); time.sleep(1)
            r2 = texts()
            api("TitleNextRow", input=str(n)); time.sleep(1)
            r3 = texts()
            rec(A, "data link row 2", r2 == ("KIM CHEOLSU", "Anchor"), f"{r2} {t1[:40]} {t2[:40]}")
            rec(A, "data link next row", r3 == ("LEE YOUNGHEE", "Producer"), r3)
            api("SetText", input=str(n), selectedName=name_id, value="QC")   # bound: SetText path still answers
        api("DataSourceRemove", value="QC People")

    # new editor / desk / captions screens render (offscreen, both modes)
    for hook in ("titledeskbulk", "titledeskbatch", "captioncorrections", "captioncorrections:국정 감사",
                 "datalink:desk"):
        p = os.path.join(OUT, f"view-{hook.replace(':', '_').replace(' ', '_')}.png")
        if os.path.exists(p): os.remove(p)
        s, t = api("SnapshotView", value=f"{hook},{p}")
        rec(A, f"view {hook}", wait_file(p), t[:60])
    for name in ("lower.htitle", "dummy-lower.psd"):
        n = made.get(name)
        if not n: continue
        for hook in ("titleeditor", "titlequick"):
            p = os.path.join(OUT, f"view-{hook}-{name}.png")
            if os.path.exists(p): os.remove(p)
            s, t = api("SnapshotView", value=f"{hook}:{n},{p}")
            rec(A, f"view {hook} {name}", wait_file(p), t[:60])
            time.sleep(2)   # titlequick puts the editor mode back 1.5 s later: don't race the next shot
    # Virtual PTZ joystick panel (3.0.1): a video input → two virtual cameras → the control panel
    bars = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../build/stress/media/04_h264_1080p50_bars.mp4")
    if os.path.exists(bars):
        api("AddInput", value=f"Video|{os.path.abspath(bars)}"); time.sleep(2)
        src = tlib.input_number(title="04_h264_1080p50_bars.mp4")
        s, t = api("VirtualPTZCreate", input=str(src), value="Cam A,Cam B"); time.sleep(2)
        p = os.path.join(OUT, "view-ptzvirtual.png")
        if os.path.exists(p): os.remove(p)
        s, t = api("SnapshotView", value="ptzvirtual,-")   # live picture: a real window, captured by id
        time.sleep(3)
        w = [x for x in tlib.windows() if x["name"] == "Snapshot ptzvirtual"]
        rec(A, "view ptzvirtual", bool(w) and tlib.shot(w[0]["id"], p), t[:60])
    rec(A, "alive at the end", tlib.alive(), f"crashes {tlib.crashes()}")


if __name__ == "__main__":
    main()
