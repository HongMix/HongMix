"""HongMix "dummy full test" (3.0.1, QC item for every release): every file type a feature reads is made here
from scratch (no footage of people, no company material), fed to a running TEST build, and checked item by item.

  python3 scripts/regress/dummy.py make            # write the dummy files into $HONGMIX_REGRESS_DIR/dummy
  python3 scripts/regress/dummy.py data            # data sources: CSV/TSV/Excel/JSON/XML/RSS/Atom, file + local HTTP
  python3 scripts/regress/dummy.py google URL...   # Google Sheets address forms (public sheets; contents never printed)
  python3 scripts/regress/dummy.py features        # video/audio/image/PDF/titles/LUT/captions CSV/project/Video Cue/Audio Player
  python3 scripts/regress/dummy.py report          # the format × item table (markdown) from results.jsonl

Same rules as run_all.py: back up the operator's settings first, run against the test build only (API on
127.0.0.1:8088, this Mac), restore byte-for-byte afterwards. Needs ffmpeg for the extra video files.
Test hooks used (this Mac only): DataSourceSet / DataSourceDump / DataSourceRemove / DataSourceResolve /
DataSourceTabs / TitleDump / TestDump / ProjectSaveTo / ProjectOpenFrom / CaptionCorrect.
"""
import http.server, json, os, shutil, socketserver, subprocess, sys, threading, time, zipfile
import xml.etree.ElementTree as ET
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api, rec

D = os.path.join(tlib.REG, "dummy")
OUT = tlib.T

# One logical table in every data format: name (Korean, comma, quotes, newline), score (number), logo (an image
# file next to the data), color, show (TRUE/FALSE), note (blank cells).
ROWS = [
    ["홍길동", "3", "logo.png", "#FF0000", "TRUE", "첫 행"],
    ['Kim, "Jr"', "12", "logo.png", "#00FF00", "FALSE", ""],
    ["줄\n바꿈", "0", "logo.png", "#0000FF", "TRUE", "메모"],
    ["Ana María", "7.5", "logo.png", "#FFFF00", "FALSE", ""],
    ["이순신", "-2", "logo.png", "#FFFFFF", "TRUE", "마지막"],
]
HEAD = ["Name", "Score", "Logo", "Color", "Show", "Note"]


def csv_cell(v, sep):
    return '"' + v.replace('"', '""') + '"' if any(c in v for c in (sep, '"', "\n")) else v


def write(name, data, mode="w"):
    p = os.path.join(D, name)
    with open(p, mode, **({} if "b" in mode else {"encoding": "utf-8", "newline": ""})) as f:
        f.write(data)
    return p


# ---------- xlsx writer (no third-party modules): strings, numbers, blanks, a date, several sheets ----------
def col(i):
    s = ""
    i += 1
    while i:
        i, r = divmod(i - 1, 26)
        s = chr(65 + r) + s
    return s


def xlsx(path, sheets):
    """sheets: [(name, rows)], a cell is str, int/float, None (blank) or ("date", serial)."""
    strings, idx = [], {}

    def si(s):
        if s not in idx:
            idx[s] = len(strings); strings.append(s)
        return idx[s]
    def esc(s):
        return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;")
    sheet_xml = []
    for _, rows in sheets:
        out = []
        for r, row in enumerate(rows):
            cells = []
            for c, v in enumerate(row):
                ref = f"{col(c)}{r + 1}"
                if v is None:
                    continue
                if isinstance(v, tuple):
                    cells.append(f'<c r="{ref}" s="1"><v>{v[1]}</v></c>')
                elif isinstance(v, (int, float)):
                    cells.append(f'<c r="{ref}"><v>{v}</v></c>')
                else:
                    cells.append(f'<c r="{ref}" t="s"><v>{si(v)}</v></c>')
            out.append(f'<row r="{r + 1}">' + "".join(cells) + "</row>")
        sheet_xml.append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                         '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
                         + "".join(out) + "</sheetData></worksheet>")
    ns = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"'
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml",
                   '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
                   '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                   '<Default Extension="xml" ContentType="application/xml"/>'
                   '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
                   + "".join(f'<Override PartName="/xl/worksheets/sheet{i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>' for i in range(len(sheets)))
                   + '<Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>'
                   '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>')
        z.writestr("_rels/.rels", '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                   '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>')
        z.writestr("xl/workbook.xml", f'<?xml version="1.0" encoding="UTF-8"?><workbook {ns}><sheets>'
                   + "".join(f'<sheet name="{esc(n)}" sheetId="{i + 1}" r:id="rId{i + 1}"/>' for i, (n, _) in enumerate(sheets))
                   + "</sheets></workbook>")
        z.writestr("xl/_rels/workbook.xml.rels", '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                   + "".join(f'<Relationship Id="rId{i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet{i + 1}.xml"/>' for i in range(len(sheets)))
                   + f'<Relationship Id="rId{len(sheets) + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
                   + f'<Relationship Id="rId{len(sheets) + 2}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/></Relationships>')
        for i, x in enumerate(sheet_xml):
            z.writestr(f"xl/worksheets/sheet{i + 1}.xml", x)
        z.writestr("xl/sharedStrings.xml", '<?xml version="1.0" encoding="UTF-8"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
                   + "".join(f'<si><t xml:space="preserve">{esc(s)}</t></si>' for s in strings) + "</sst>")
        z.writestr("xl/styles.xml", '<?xml version="1.0" encoding="UTF-8"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
                   '<fonts count="1"><font/></fonts><fills count="1"><fill/></fills><borders count="1"><border/></borders>'
                   '<cellStyleXfs count="1"><xf/></cellStyleXfs><cellXfs count="2"><xf/><xf numFmtId="14" applyNumberFormat="1"/></cellXfs></styleSheet>')


def pdf(path, pages):
    """A minimal valid PDF with `pages` pages, each a big page number (Helvetica)."""
    objs = ["<< /Type /Catalog /Pages 2 0 R >>", None, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    kids = []
    for n in range(pages):
        content = f"BT /F1 160 Tf 300 250 Td (Slide {n + 1}) Tj ET".encode()
        objs.append(f"<< /Length {len(content)} >>\nstream\n" + content.decode() + "\nendstream")
        objs.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 1280 720] /Contents {len(objs)} 0 R /Resources << /Font << /F1 3 0 R >> >> >>")
        kids.append(len(objs))
    objs[1] = "<< /Type /Pages /Kids [" + " ".join(f"{k} 0 R" for k in kids) + f"] /Count {pages} >>"
    out = b"%PDF-1.4\n"
    offs = []
    for i, o in enumerate(objs):
        offs.append(len(out))
        out += f"{i + 1} 0 obj\n{o}\nendobj\n".encode()
    xref = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode() + "".join(f"{o:010d} 00000 n \n" for o in offs).encode()
    out += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    open(path, "wb").write(out)


def cube(path, warm):
    lines = ["TITLE \"dummy\"", "LUT_3D_SIZE 2"]
    for b in (0, 1):
        for g in (0, 1):
            for r in (0, 1):
                lines.append(f"{min(1, r * (1.0 if not warm else 1.0)):.4f} {g * (0.9 if warm else 1):.4f} {b * (0.7 if warm else 1):.4f}")
    open(path, "w").write("\n".join(lines) + "\n")


def make():
    if os.path.isdir(D):
        shutil.rmtree(D)
    os.makedirs(D)
    shutil.copy(os.path.join(tlib.MEDIA, "31_png_alpha_corner_logo.png"), os.path.join(D, "logo.png"))
    # CSV comma (UTF-8 BOM, quotes, newline in a cell, Korean), semicolon, TSV, plain text
    write("comma.csv", "﻿" + ",".join(HEAD) + "\r\n" + "\r\n".join(",".join(csv_cell(v, ",") for v in r) for r in ROWS) + "\r\n")
    write("semicolon.csv", ";".join(HEAD) + "\n" + "\n".join(";".join(csv_cell(v, ";") for v in r) for r in ROWS) + "\n")
    write("tabs.tsv", "\t".join(HEAD) + "\n" + "\n".join("\t".join(v.replace("\n", " ") for v in r) for r in ROWS) + "\n")
    # Excel: data sheet (numbers as numbers, blanks, a date), a second sheet, an empty sheet
    xr = [HEAD + ["Date"]]
    for k, r in enumerate(ROWS):
        xr.append([r[0], float(r[1]) if "." in r[1] else int(r[1]), r[2], r[3], r[4], r[5] or None, ("date", 46371 + k)])
    xlsx(os.path.join(D, "book.xlsx"), [("Scores", xr), ("Teams", [["Team", "City"], ["Seoul", "서울"], ["Busan", "부산"]]), ("Empty", [])])
    # JSON: top-level array, nested array behind a path, deep path, number/bool/null, empty array
    objs = [{"name": r[0], "score": float(r[1]) if "." in r[1] else int(r[1]), "logo": r[2], "color": r[3], "show": r[4] == "TRUE",
             "note": r[5] or None, "team": {"city": "서울", "rank": k + 1}} for k, r in enumerate(ROWS)]
    write("array.json", json.dumps(objs, ensure_ascii=False, indent=1))
    write("nested.json", json.dumps({"meta": {"v": 1}, "data": {"games": objs, "empty": []}}, ensure_ascii=False))
    write("deep.json", json.dumps({"a": {"b": {"c": {"items": objs}}}}, ensure_ascii=False))
    write("emptyarr.json", json.dumps({"data": []}))
    # XML with attributes and child elements; RSS 2.0; Atom
    def x(s): return s.replace("&", "&amp;").replace("<", "&lt;").replace('"', "&quot;")
    write("players.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\"?><players>" + "".join(
        f'<player id="{k + 1}" color="{r[3]}"><name>{x(r[0])}</name><score>{r[1]}</score><logo>{r[2]}</logo><show>{r[4]}</show></player>'
        for k, r in enumerate(ROWS)) + "</players>")
    write("feed.rss", '<?xml version="1.0"?><rss version="2.0"><channel><title>Dummy</title>' + "".join(
        f'<item><title>{x(r[0])}</title><link>http://127.0.0.1/{k}</link><description>{r[1]}</description>'
        f'<enclosure url="http://127.0.0.1/{k}.png" type="image/png"/></item>' for k, r in enumerate(ROWS)) + "</channel></rss>")
    write("feed.atom", '<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom"><title>Dummy</title>' + "".join(
        f'<entry><title>{x(r[0])}</title><id>urn:{k}</id><updated>2026-12-15T00:00:0{k}Z</updated></entry>' for k, r in enumerate(ROWS)) + "</feed>")
    # broken files
    write("broken.json", '{"data": [1, 2,')
    # 3.0.1: absurd nesting must be refused as bad data, never overflow the reader's stack
    write("bomb.json", "[" * 20000 + "]" * 20000)
    write("bomb.xml", "<a>" * 20000 + "</a>" * 20000)
    write("broken.xml", "<players><player><name>x</name></players")
    write("broken.xlsx", b"PK\x03\x04 not really a zip", "wb")
    # caption corrections CSV (BOM, header, comment)
    write("corrections.csv", "﻿원문,교정문\n# comment\n홍믹스,HongMix\n스위쳐,스위처\n")
    # LUTs: warm, identity, broken
    cube(os.path.join(D, "warm.cube"), True)
    cube(os.path.join(D, "identity.cube"), False)
    write("broken.cube", "LUT_3D_SIZE 33\n0 0\n")
    # PDF (3 pages), a photos folder, broken PDF
    pdf(os.path.join(D, "slides.pdf"), 3)
    write("broken.pdf", "%PDF-1.4 nope")
    os.makedirs(os.path.join(D, "photos"))
    for f in ("30_png_1080p_opaque.png", "32_jpg_4032x3024_large.jpg", "31_png_alpha_corner_logo.png"):
        shutil.copy(os.path.join(tlib.MEDIA, f), os.path.join(D, "photos", f))
    # extra video: variable frame rate, audio-only AAC, broken MP4
    ff = "ffmpeg -v error -y "
    subprocess.run(ff + f"-f lavfi -i testsrc2=s=1280x720:r=60:d=6 -vf \"select='not(mod(n\\,3))+lt(mod(t\\,2)\\,1)',setpts=N/(30*TB)\" "
                   f"-fps_mode vfr -c:v libx264 -pix_fmt yuv420p '{D}/vfr.mp4'", shell=True)
    subprocess.run(ff + f"-f lavfi -i sine=frequency=880:duration=6 -c:a aac '{D}/audio_only.m4a'", shell=True)
    write("broken.mp4", b"\x00\x00\x00\x18ftypmp42" + os.urandom(4000), "wb")
    # Audio Player folder
    os.makedirs(os.path.join(D, "music"))
    for f in ("20_tone_1k_48k_stereo.wav", "21_tone_440_44k_stereo.mp3", "22_tone_250_48k_stereo.m4a"):
        shutil.copy(os.path.join(tlib.MEDIA, f), os.path.join(D, "music", f))
    print("dummy files:", len(os.listdir(D)), "in", D)


# ---------- helpers ----------
def dump(name):
    f = os.path.join(OUT, "ds.json")
    if os.path.exists(f): os.remove(f)
    api("DataSourceDump", value=f"{name},{f}")
    try: return json.load(open(f))
    except Exception: return {}


def wait_loaded(name, timeout=12, cond=None):
    t0 = time.time()
    while time.time() - t0 < timeout:
        d = dump(name)
        if d and (d.get("loaded") or d.get("failed")) and (cond is None or cond(d)):
            return d
        time.sleep(0.4)
    return dump(name)


def title_fields(inp):
    f = os.path.join(OUT, "title.json")
    if os.path.exists(f): os.remove(f)
    api("TitleDump", input=inp, value=f)
    try: return {x["id"]: x for x in json.load(open(f))}
    except Exception: return {}


def test_dump():
    f = os.path.join(OUT, "test.json")
    if os.path.exists(f): os.remove(f)
    api("TestDump", value=f)
    try: return json.load(open(f))
    except Exception: return {}


def inputs():
    return [(i.get("number"), i.get("title"), i.get("type"), i.get("hmState") or i.get("state"), i.get("hmStatus") or "",
             i.get("duration"), i.get("lutState") or "") for i in ET.fromstring(tlib.state()).find("inputs")]


class Server:
    """Serves the dummy folder on 127.0.0.1 (a free port) for the URL cases."""
    def __enter__(self):
        h = lambda *a, **k: http.server.SimpleHTTPRequestHandler(*a, directory=D, **k)
        http.server.SimpleHTTPRequestHandler.log_message = lambda *a: None
        self.httpd = socketserver.TCPServer(("127.0.0.1", 0), h)
        self.port = self.httpd.server_address[1]
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()
        return self
    def __exit__(self, *a):
        self.httpd.shutdown(); self.httpd.server_close()


# ---------- data sources ----------
# (label, file, format to expect, path, rows, cols, first header)
DATA = [
    ("CSV comma+BOM", "comma.csv", "", 5, 6, "Name"),
    ("CSV semicolon", "semicolon.csv", "", 5, 6, "Name"),
    ("TSV", "tabs.tsv", "", 5, 6, "Name"),
    ("Excel sheet 1", "book.xlsx", "", 5, 7, "Name"),
    ("Excel sheet by name", "book.xlsx", "Teams", 2, 2, "Team"),
    ("JSON top array", "array.json", "", 5, None, "name"),
    ("JSON nested path", "nested.json", "data.games", 5, None, "name"),
    ("JSON auto (first array)", "nested.json", "", 5, None, "name"),
    ("JSON deep path", "deep.json", "a.b.c.items", 5, None, "name"),
    ("XML attrs+children", "players.xml", "", 5, None, "color"),  # attributes come first, A→Z (XMLParser gives no order)
    ("RSS", "feed.rss", "", 5, None, "title"),
    ("Atom", "feed.atom", "", 5, None, "title"),
]
NAME_COL = {"CSV": "Name", "TSV": "Name", "Excel": "Name", "JSON": "name", "XML": "name", "RSS": "title", "Atom": "title"}


def data_case(label, url, path, rows, cols, first, full):
    A = "Data · " + label
    name = "DM " + label
    api("DataSourceRemove", value=name)
    api("DataSourceAdd", value=f"{name},{url}")
    if path:
        api("DataSourceSet", value=f"{name},path,{path}")
    d = wait_loaded(name, cond=lambda d: len(d.get("rows", [])) == rows)
    rec(A, "rows", len(d.get("rows", [])) == rows, f"{len(d.get('rows', []))} (want {rows}) · {d.get('status', '')[:80]}")
    hs = d.get("headers", [])
    if cols is not None:
        rec(A, "columns", len(hs) == cols, f"{len(hs)} (want {cols})")
    rec(A, "first header", bool(hs) and hs[0] == first, hs[:4])
    if not full or rows < 3:      # row stepping / bindings need ≥3 rows and the name column
        api("DataSourceRemove", value=name); return
    # first row is header off → one more row, generic headers
    if "JSON" not in label and "XML" not in label and "RSS" not in label and "Atom" not in label:
        api("DataSourceSet", value=f"{name},header,off")
        d2 = wait_loaded(name, cond=lambda d: len(d.get("rows", [])) == rows + 1)
        rec(A, "header off: +1 row", len(d2.get("rows", [])) == rows + 1, len(d2.get("rows", [])))
        api("DataSourceSet", value=f"{name},header,on"); wait_loaded(name, cond=lambda d: len(d.get("rows", [])) == rows)
    # transpose and back
    api("DataSourceSet", value=f"{name},transpose,on")
    d3 = wait_loaded(name, cond=lambda d: d.get("headers") != hs)
    api("DataSourceSet", value=f"{name},transpose,off")
    d4 = wait_loaded(name, cond=lambda d: d.get("headers") == hs)
    rec(A, "row ↔ column and back", d3.get("headers") != hs and d4.get("headers") == hs and len(d3.get("rows", [])) > 0,
        f"{len(d3.get('headers') or [])}×{len(d3.get('rows', []))} → {len(d4.get('headers') or [])}×{len(d4.get('rows', []))}")
    # next / previous row
    api("DataSourceSelectRow", value=f"{name},,0")  # vMix index: 0 = first row
    api("DataSourceNextRow", value=name); api("DataSourceNextRow", value=name)
    r2 = dump(name).get("row")
    api("DataSourcePreviousRow", value=name)
    r1 = dump(name).get("row")
    rec(A, "next / previous row", r2 == 3 and r1 == 2, (r2, r1))
    # auto next row
    api("DataSourceSelectRow", value=f"{name},,0")  # vMix index: 0 = first row
    api("DataSourceSet", value=f"{name},autonextseconds,1")
    api("DataSourceAutoNextOn", value=name); time.sleep(2.6); api("DataSourceAutoNextOff", value=name)
    ra = dump(name).get("row")
    rec(A, "auto next row", ra is not None and ra >= 2, ra)
    api("DataSourceSelectRow", value=f"{name},,0")  # vMix index: 0 = first row
    # title bindings: text (name column), color, visible, image
    key = NAME_COL[label.split()[0]]
    n0 = len(inputs())
    api("AddInput", value="Title|LowerThird"); api("AddInput", value="Title|Logo"); time.sleep(1)
    lt, logo = str(n0 + 1), str(n0 + 2)
    api("DataSourceBind", input=lt, selectedName="Headline.Text", value=f"{name},{key}")
    want = d.get("rows", [[""]])[0][hs.index(key)] if key in hs else None
    time.sleep(1)
    got = title_fields(lt).get("Headline.Text", {}).get("text")
    rec(A, "title text", want is not None and got == want, (got, want))
    if any(h.lower() == "color" for h in hs):
        c = [h for h in hs if h.lower() == "color"][0]
        api("DataSourceBind", input=lt, selectedName="Description.Text", value=f"{name},{c},color")
        sh = [h for h in hs if h.lower() == "show"]
        if sh: api("DataSourceBind", input=lt, selectedName="Headline.Text", value=f"{name},{sh[0]},visible")
        time.sleep(1)
        f = title_fields(lt)
        rec(A, "title color", f.get("Description.Text", {}).get("color", "").upper().startswith("#FF0000"), f.get("Description.Text", {}).get("color"))
        if sh:
            rec(A, "title visible (TRUE)", f.get("Headline.Text", {}).get("visible") is True, f.get("Headline.Text", {}).get("visible"))
            api("DataSourceNextRow", value=name); time.sleep(1)
            rec(A, "title visible (FALSE row)", title_fields(lt).get("Headline.Text", {}).get("visible") is False, "")
            api("DataSourceSelectRow", value=f"{name},,0")  # vMix index: 0 = first row
    lg = [h for h in hs if h.lower() == "logo"]
    if lg:
        api("DataSourceBind", input=logo, selectedName="Logo.Source", value=f"{name},{lg[0]},image"); time.sleep(1)
        img = title_fields(logo).get("Logo.Source", {}).get("image", "")
        rec(A, "title image", img.endswith("logo.png"), img[-60:])
    # freeze on air: the row shown on air holds until it leaves Program
    api("DataSourceFreezeOn", value=name); api("CutDirect", input=lt); time.sleep(1)
    before = title_fields(lt).get("Headline.Text", {}).get("text")
    api("DataSourceNextRow", value=name); time.sleep(1.2)
    held = title_fields(lt).get("Headline.Text", {}).get("text")
    api("CutDirect", input=logo); time.sleep(1.5)
    after = title_fields(lt).get("Headline.Text", {}).get("text")
    rec(A, "freeze on air", before == held and after != before, (before, held, after))
    api("DataSourceFreezeOff", value=name)
    api("RemoveInput", input=logo); api("RemoveInput", input=lt)
    api("DataSourceRemove", value=name)


def refresh_case():
    """Polling picks up a changed file; a broken change keeps the last good table."""
    A = "Data · refresh"
    p = os.path.join(D, "live.csv")
    open(p, "w").write("Name,Score\nA,1\nB,2\n")
    api("DataSourceRemove", value="DM live")
    api("DataSourceAdd", value=f"DM live,{p}")
    api("DataSourceSet", value="DM live,poll,1")
    wait_loaded("DM live", cond=lambda d: len(d.get("rows", [])) == 2)
    open(p, "w").write("Name,Score\nA,1\nB,2\nC,3\n")
    d = wait_loaded("DM live", timeout=6, cond=lambda d: len(d.get("rows", [])) == 3)
    rec(A, "poll 1 s picks up a new row", len(d.get("rows", [])) == 3, len(d.get("rows", [])))
    os.remove(p)
    d = wait_loaded("DM live", timeout=6, cond=lambda d: d.get("failed"))
    rec(A, "file removed: error shown, last rows kept", d.get("failed") and len(d.get("rows", [])) == 3, d.get("status", "")[:80])
    api("DataSourceRemove", value="DM live")


ERRORS = [
    ("broken JSON", "broken.json", "JSON을 읽을 수 없음"),
    ("broken XML", "broken.xml", "XML을 읽을 수 없음"),
    ("broken Excel", "broken.xlsx", "Excel 파일(.xlsx)이 아닙니다"),
    ("missing file", "nothere.csv", "파일 없음: nothere.csv"),
    ("JSON path missing", "nested.json|data.nope", "경로를 찾을 수 없음: data.nope"),
    ("JSON empty array", "emptyarr.json|data", "0행"),
    ("JSON nested 20000 deep (no crash)", "bomb.json", "JSON을 읽을 수 없음"),
    ("XML nested 20000 deep (no crash)", "bomb.xml", "XML을 읽을 수 없음"),
]


def error_cases(srv):
    for label, f, want in ERRORS + [("URL 404", "http404", "HTTP 404")]:
        A = "Data · errors"
        name = "DM err " + label
        path = ""
        if "|" in f: f, path = f.split("|")
        url = f"http://127.0.0.1:{srv.port}/missing.json" if f == "http404" else os.path.join(D, f)
        api("DataSourceRemove", value=name)
        api("DataSourceAdd", value=f"{name},{url}")
        if path: api("DataSourceSet", value=f"{name},path,{path}")
        d = wait_loaded(name, cond=lambda d: want in d.get("status", ""))
        st = d.get("status", "")
        alt = {"JSON을 읽을 수 없음": "Can't read the JSON", "XML을 읽을 수 없음": "Can't read the XML"}.get(want, want)
        rec(A, label, (want in st or alt in st) and tlib.alive(), st[:100])
        api("DataSourceRemove", value=name)


def mark(cmd):
    with open(tlib.RESULTS, "a") as f: f.write(json.dumps({"area": "_run", "name": cmd, "pass": True, "detail": ""}) + "\n")


# "Find path…" (3.0.1): the tree offers the right table paths, each with its row count
PATHS = [("nested.json", "data.games", 5), ("nested.json", "data.empty", 0), ("deep.json", "a.b.c.items", 5),
         ("array.json", "", 5), ("players.xml", "player", 5), ("feed.rss", "channel/item", 5), ("feed.atom", "entry", 5),
         ("book.xlsx", "Scores", 5), ("book.xlsx", "Teams", 2)]


def path_tree_cases():
    trees = {}
    for f, pick, rows in PATHS:
        if f not in trees:
            n = "DM path " + f
            api("DataSourceRemove", value=n); api("DataSourceAdd", value=f"{n},{os.path.join(D, f)}"); time.sleep(1)
            o = os.path.join(OUT, "pathtree.json")
            if os.path.exists(o): os.remove(o)
            api("DataSourcePathTree", value=f"{n},{o}")
            for _ in range(30):
                if os.path.exists(o): break
                time.sleep(0.2)
            time.sleep(0.3)
            trees[f] = json.load(open(o)) if os.path.exists(o) else []
            api("DataSourceRemove", value=n)
        hit = [x for x in trees[f] if x.get("pick") == pick and x["kind"] in ("array", "repeating", "sheet")]
        rec("Data · Find path", f"{f} → '{pick or '(top)'}'", bool(hit) and hit[0].get("rows") == rows,
            f"{hit[0].get('rows') if hit else 'not offered'} rows (want {rows})")
    # clicking a value picks the array above it
    vals = [x for x in trees.get("nested.json", []) if x["kind"] == "value" and x["depth"] >= 3]
    rec("Data · Find path", "a field inside an array picks that array", bool(vals) and vals[0]["pick"] == "data.games",
        vals[0]["pick"] if vals else "no field")


def data():
    mark("data")
    with Server() as srv:
        for label, f, path, rows, cols, first in DATA:
            data_case(label + " (file)", os.path.join(D, f), path, rows, cols, first, full=True)
            data_case(label + " (URL)", f"http://127.0.0.1:{srv.port}/{f}", path, rows, cols, first, full=False)
        refresh_case()
        error_cases(srv)
    resolve_cases()
    path_tree_cases()


def google(urls):
    """Public sheets: only row counts and statuses are recorded, never contents."""
    mark("google")
    for k, u in enumerate(urls):
        name = f"DM google {k + 1}"
        api("DataSourceRemove", value=name)
        api("DataSourceAdd", value=f"{name},{u}")
        d = wait_loaded(name, timeout=20)
        form = "pub" if "/d/e/" in u else ("?gid" if "?gid=" in u else ("#gid" if "#gid=" in u else "no gid"))
        rec("Data · Google Sheets", f"address {k + 1} ({form})", len(d.get("rows", [])) > 0 and not d.get("failed"),
            f"{len(d.get('rows', []))} rows")
        f = os.path.join(OUT, "tabs.txt")
        if os.path.exists(f): os.remove(f)
        api("DataSourceTabs", value=f"{f},{u}"); time.sleep(4)
        n = open(f).read() if os.path.exists(f) else "?"
        if form != "pub":
            rec("Data · Google Sheets", f"address {k + 1}: tab list", n.isdigit() and int(n) > 0, f"{n} tabs")
        api("DataSourceRemove", value=name)


def resolve_cases():
    """Google Sheets address forms → the CSV address HongMix reads (no network)."""
    G = "https://docs.google.com/spreadsheets"
    cases = [(G + "/d/e/2PACX-T/pubhtml", G + "/d/e/2PACX-T/pub?output=csv"),
             (G + "/d/e/2PACX-T/pub?output=csv", G + "/d/e/2PACX-T/pub?output=csv"),
             (G + "/d/e/2PACX-T/pubhtml?gid=55&single=true", G + "/d/e/2PACX-T/pub?output=csv&gid=55&single=true"),
             (G + "/d/XYZ/edit?usp=sharing", G + "/d/XYZ/export?format=csv"),
             (G + "/d/XYZ/edit#gid=77", G + "/d/XYZ/export?format=csv&gid=77"),
             (G + "/d/XYZ/edit?gid=77#gid=77", G + "/d/XYZ/export?format=csv&gid=77")]
    f = os.path.join(OUT, "resolve.txt")
    for u, want in cases:
        if os.path.exists(f): os.remove(f)
        api("DataSourceResolve", value=f"{f},{u}"); time.sleep(0.4)
        got = open(f).read() if os.path.exists(f) else "?"
        rec("Data · Google Sheets", "address form " + u[len(G):], got == want, got[len(G):])


# ---------- other features ----------
def add_and_check(A, label, value, expect_ok=True, wait=4, want_status=None):
    n0 = len(inputs())
    s, t = api("AddInput", value=value)
    time.sleep(wait)
    ins = inputs()
    if len(ins) <= n0:
        rec(A, label, not expect_ok, f"not added: {t[:80]}")
        return None
    i = ins[-1]
    if expect_ok:
        good = i[3] not in ("Error", "error") and (want_status is None or want_status in i[4])
        rec(A, label, good, f"state={i[3]} dur={i[5]} {i[4][:60]}")
    else:
        rec(A, label + " (broken: clear error, no crash)", tlib.alive() and (i[3] in ("Error", "error") or i[4] != ""), f"state={i[3]} {i[4][:80]}")
    return i[0]


def features():
    mark("features")
    A = "Media"
    nums = []
    for f in sorted(os.listdir(tlib.MEDIA)):
        if f.endswith((".mp4", ".mov", ".webm", ".mpg", ".mkv", ".wav", ".mp3", ".m4a")):
            nums.append(add_and_check(A, f, "Video|" + os.path.join(tlib.MEDIA, f)))
    nums.append(add_and_check(A, "variable frame rate (vfr.mp4)", "Video|" + os.path.join(D, "vfr.mp4")))
    nums.append(add_and_check(A, "audio only AAC (audio_only.m4a)", "Video|" + os.path.join(D, "audio_only.m4a")))
    nums.append(add_and_check(A, "broken.mp4", "Video|" + os.path.join(D, "broken.mp4"), expect_ok=False, wait=5))
    nums.append(add_and_check(A, "missing file", "Video|" + os.path.join(D, "nothere.mp4"), expect_ok=False, wait=4))
    for n in reversed([x for x in nums if x]): api("RemoveInput", input=n)
    A = "Images · PDF"
    nums = []
    for f in ("30_png_1080p_opaque.png", "31_png_alpha_corner_logo.png", "32_jpg_4032x3024_large.jpg", "33_gif_animated_480x270.gif"):
        nums.append(add_and_check(A, f, "Image|" + os.path.join(tlib.MEDIA, f), wait=2))
    p = add_and_check(A, "PDF 3 pages", "PDF|" + os.path.join(D, "slides.pdf"), wait=3)
    nums.append(p)
    td = test_dump()
    sl = [i for i in td.get("inputs", []) if i.get("name") == "slides"]
    rec(A, "PDF page count 3", bool(sl) and sl[0].get("slides") == 3, sl[:1])
    if p:
        api("NextItem", input=p); time.sleep(0.5)
    nums.append(add_and_check(A, "Photos folder (3 pictures)", "Photos|" + os.path.join(D, "photos"), wait=3))
    td = test_dump()
    ph = [i for i in td.get("inputs", []) if i.get("name") == "photos"]
    rec(A, "Photos count 3", bool(ph) and ph[0].get("slides") == 3, ph[:1])
    nums.append(add_and_check(A, "broken.pdf", "PDF|" + os.path.join(D, "broken.pdf"), expect_ok=False, wait=3))
    for n in reversed([x for x in nums if x]): api("RemoveInput", input=n)
    # every built-in title template
    A = "Titles"
    import re
    src = open(os.path.join(tlib.REPO, "Sources/App/Engine/TitleTemplates.swift"), encoding="utf-8").read()
    cases = re.search(r"enum TitleTemplate[^{]*\{(.*?)\n\s*var id", src, re.S).group(1)
    names = [n.strip() for line in re.findall(r"case ([^\n=]+)", cases) for n in line.split(",")]
    nums = []
    for t in names:
        n0 = len(inputs())
        api("AddInput", value="Title|" + t); time.sleep(0.3)
        # 3.0.1 "blank" (Start from a blank title) has no fields by design
        ok_ = len(inputs()) == n0 + 1 and (len(title_fields(str(n0 + 1))) > 0 or t == "blank")
        rec(A, "template " + t, ok_, "")
        if ok_: nums.append(str(n0 + 1))
    for n in reversed(nums): api("RemoveInput", input=n)
    # LUT
    A = "LUT"
    n = add_and_check(A, "input for LUT", "Colour|#808080", wait=1)
    for f, want in (("warm.cube", "loaded"), ("identity.cube", "loaded"), ("broken.cube", "")):
        api("SetLUT", input=n, value=os.path.join(D, f)); time.sleep(1.5)
        st = [i for i in inputs() if i[0] == n][0][6]
        rec(A, f, (st == "loaded") if want else (st not in ("loaded", "loading", "")), st)
    api("SetLUT", input=n, value=""); api("RemoveInput", input=n)
    # caption corrections CSV
    A = "Caption corrections CSV"
    f = os.path.join(OUT, "cap.txt")
    api("CaptionCorrect", value=f"{f}|{os.path.join(D, 'corrections.csv')}|홍믹스 스위쳐 테스트")
    got = open(f).read() if os.path.exists(f) else ""
    rec(A, "BOM + header + comment, 2 rules", got == "HongMix 스위처 테스트", got)
    # project save / open (round trip), old project file, broken project file
    A = "Project"
    for v in ("Colour|#112233", "Title|LowerThird", "Video|" + os.path.join(tlib.MEDIA, "01_h264_1080p2997_stereo48k.mp4")):
        api("AddInput", value=v)
    time.sleep(2)
    before = [i[1:3] for i in inputs()]
    # tool windows stay open while projects are replaced below (3.0.1: Title Desk crashed on a stale row index)
    for w in ("rundown", "replay", "scopes", "datasources", "scripts", "audiomixer", "prompter", "talentcue",
              "videocue", "multilayouts", "multiview", "ptz", "statistics", "titledesk", "audioplayer", "virtualptz"):
        api("OpenWindow", value=w)
    time.sleep(2)
    pf = os.path.join(OUT, "roundtrip.bmix")
    s, t = api("ProjectSaveTo", value=pf)
    rec(A, "save", os.path.exists(pf) and os.path.getsize(pf) > 100, t[:60])
    for i in reversed(inputs()): api("RemoveInput", input=i[0])
    s, t = api("ProjectOpenFrom", value=pf); time.sleep(3)
    rec(A, "open: same inputs", [i[1:3] for i in inputs()] == before, len(inputs()))
    old = os.path.join(OUT, "old-v3.bmix")
    json.dump({"version": 3, "formatID": "1080p30", "inputs": [{"kind": "color", "name": "Old colour", "color": "#FF00FF"},
                                                              {"kind": "media", "name": "Old clip", "url": os.path.join(tlib.MEDIA, "02_h264_720p5994.mp4")}],
               "outputs": []}, open(old, "w"))
    s, t = api("ProjectOpenFrom", value=old); time.sleep(3)
    rec(A, "projects replaced with tool windows open: no crash", tlib.alive() and not tlib.crashes(), tlib.crashes())
    rec(A, "open an old (v3) project", [i[1] for i in inputs()] == ["Old colour", "Old clip"], [i[1] for i in inputs()])
    bad = os.path.join(OUT, "broken.bmix"); open(bad, "w").write("{ not json")
    s, t = api("ProjectOpenFrom", value=bad)
    rec(A, "broken project: refused, current project kept", "success" not in t.lower() and len(inputs()) == 2, t[:80])
    api("ProjectOpenFrom", value=pf); time.sleep(2)
    # Video Cue list and Audio Player
    A = "Video Cue · Audio Player"
    c0 = test_dump().get("videoCue", 0)
    for f in ("01_h264_1080p2997_stereo48k.mp4", "12_h264_vertical_1080x1920.mp4", "30_png_1080p_opaque.png"):
        api("VideoCueAdd", value=os.path.join(tlib.MEDIA, f))
    time.sleep(1)
    c1 = test_dump().get("videoCue", 0)
    rec(A, "Video Cue: add 3", c1 == c0 + 3, (c0, c1))
    lf = os.path.join(OUT, "cues.hmcues")
    api("VideoCueListSave", value=lf); api("VideoCueListLoad", value=lf); time.sleep(1)
    td = test_dump()
    rec(A, "Video Cue list save + load", os.path.exists(lf) and td.get("videoCueLists", 0) >= 2, (os.path.exists(lf), td.get("videoCueLists")))
    a0 = test_dump().get("audioPlayer", 0)
    api("AudioPlayerAdd", value=os.path.join(D, "music")); time.sleep(1.5)
    a1 = test_dump().get("audioPlayer", 0)
    rec(A, "Audio Player: folder of WAV/MP3/M4A", a1 == a0 + 3, (a0, a1))
    print("crashes:", tlib.crashes())


def report():
    rows = [json.loads(l) for l in open(tlib.RESULTS) if l.strip()]
    # only the latest run of each command counts (items a newer run no longer checks drop out)
    run, keep = None, {"data": [], "google": [], "features": []}
    for r in rows:
        if r.get("area") == "_run": run = r["name"]; keep[run] = []
        elif run in keep: keep[run].append(r)
    latest = {}
    for r in keep["data"] + keep["google"] + keep["features"]: latest[(r["area"], r["name"])] = r
    out = ["| 기능 | 항목 | 결과 | 자세히 |", "|---|---|---|---|"]
    for (a, n), r in latest.items():
        out.append(f"| {a} | {n} | {'통과' if r['pass'] else '**실패**'} | {str(r['detail'])[:70].replace('|', '/')} |")
    p = os.path.join(OUT, "dummy-report.md")
    open(p, "w").write("\n".join(out) + "\n")
    bad = sum(1 for r in latest.values() if not r["pass"])
    print(p, len(latest), "items,", bad, "failed")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "report"
    if cmd == "make": make(); sys.exit()
    if cmd == "report": report(); sys.exit()
    if not tlib.alive(): raise SystemExit("test build not answering")
    tlib.ours_only()
    {"data": data, "features": features}.get(cmd, lambda: google(sys.argv[2:]))()
    print("crashes:", tlib.crashes())
