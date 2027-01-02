#!/usr/bin/env python3
"""English UI check: every Korean L("…") / Lf("…") / WL("…") key in Sources/App must exist in Resources/en.json,
and L() must not be cached in a `static let` (it would keep the first language after a switch).
Korean texts of the C core (status messages, Sources/Core) are looked up like the app does it (LocalizedTemplates in
Localization.swift): the exact text, or a "%@" template that matches it.
2.9.5, the other way: every Korean key in en.json must still be used — each Korean piece of it (split at %@ / %s /
%d … placeholders) must appear somewhere in Sources/ or Resources/ — so the file doesn't grow back with dead text.
The other languages (Resources/nl.json, fr.json …) have the keys of en.json. A text they lack is shown in English, so that is only
counted here; wrong placeholders and keys en.json no longer has are errors (--tidy removes those keys).
Run by build-cli.sh; exit 1 = missing translations, cached L() or stale keys (listed)."""
import json, os, re, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
en = json.load(open(os.path.join(root, "Resources/en.json"), encoding="utf-8"))
hangul = re.compile("[가-힣]")
call = re.compile(r'\b(?:Lf?|WL|UpdateNotice\.say)\(\s*"((?:[^"\\\n]|\\.)*)"')   # WL = web remote (KO + EN)
static_let = re.compile(r'^\s*(?:private |fileprivate )?static let \w+[^=\n]*=\s*(.*)$')

def unescape(s):
    return re.sub(r'\\(.)', lambda m: {"n": "\n", "t": "\t", '"': '"', "\\": "\\"}.get(m.group(1), m.group(0)), s)

missing, cached = [], []
for d, _, files in os.walk(os.path.join(root, "Sources/App")):
    for f in sorted(files):
        if not f.endswith(".swift"):
            continue
        path = os.path.join(d, f)
        rel = os.path.relpath(path, root)
        for n, line in enumerate(open(path, encoding="utf-8"), 1):
            if line.lstrip().startswith("//"):
                continue
            for m in call.finditer(line):
                k = m.group(1)
                if "\\(" in k or not hangul.search(k):
                    continue
                if unescape(k) not in en:
                    missing.append(f"{rel}:{n}: {unescape(k)!r}")
            sl = static_let.match(line)
            if sl and call.search(sl.group(1)) and hangul.search(sl.group(1)):
                cached.append(f"{rel}:{n}: static let with L() — use a computed static var")

# C core: every line of a status text with its %s / %d filled in must find an exact key or a template
c_arg = re.compile(r"(?:%[-+ #0]*\d*(?:\.\d+)?(?:ll|l|h|z)?[sdiufxXcgeE])+")
c_text = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
templates = [re.compile("(.*?)".join(map(re.escape, k.split("%@"))), re.S) for k in en if "%@" in k and hangul.search(k)]
def found(s):
    return s in en or any(t.fullmatch(s) for t in templates)
for f in sorted(os.listdir(os.path.join(root, "Sources/Core"))):
    if not f.endswith((".c", ".h", ".cpp", ".mm")):
        continue
    for n, line in enumerate(open(os.path.join(root, "Sources/Core", f), encoding="utf-8"), 1):
        if line.lstrip().startswith(("//", "/*", "*")):
            continue
        for m in c_text.finditer(re.sub(r"\s//.*", "", line)):
            for part in unescape(m.group(1)).split("\n"):
                s = c_arg.sub("X", part)
                # a piece that is put together with another text ("…: " + reason, a note behind the status) counts with it
                if hangul.search(s) and not any(found(a + s + b) for a in ("", "X") for b in ("", "X")):
                    missing.append(f"Sources/Core/{f}:{n}: {part!r}")

# stale keys: nothing in the sources can produce them any more
corpus = []
for base in ("Sources", "Resources"):
    for d, _, files in os.walk(os.path.join(root, base)):
        for f in files:
            p = os.path.join(d, f)
            if base == "Resources" and re.fullmatch(r"[a-z]{2}\.json", f):
                continue
            if not re.search(r"\.(swift|c|h|m|mm|cpp|metal|js|html|css|json|txt|strings|plist)$", f):
                continue
            try:
                corpus.append(open(p, encoding="utf-8").read())
            except (UnicodeDecodeError, OSError):
                pass
text = "\n".join(corpus)
text_un = text.replace("\\n", "\n").replace('\\"', '"').replace("\\\\", "\\")
placeholder = re.compile(r"%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?(?:ll|l|h)?[@sdifuxXcgeE%]")
stale = []
for k in en:
    pieces = [c for c in placeholder.split(k) if hangul.search(c)]
    if pieces and not all(c in text or c in text_un for c in pieces):
        stale.append(f"Resources/en.json: {k!r} — no longer used (remove it)")

# the other languages
used = lambda t: [p for p in placeholder.findall(t) if " " not in p]      # not "50% for"
wrong = []
for code in sorted(f[:2] for f in os.listdir(os.path.join(root, "Resources")) if re.fullmatch(r"(?!en)[a-z]{2}\.json", f)):
    path = os.path.join(root, f"Resources/{code}.json")
    other = json.load(open(path, encoding="utf-8"))
    gone = [k for k in other if k not in en]
    if gone and "--tidy" in sys.argv:
        other = {k: v for k, v in other.items() if k in en}; gone = []
        open(path, "w", encoding="utf-8").write(json.dumps(other, ensure_ascii=False, indent=2) + "\n")
    wrong += [f"{code}.json: {k!r} — not in en.json (run with --tidy)" for k in gone]
    wrong += [f"{code}.json: {k!r} — placeholders {used(other[k])}, English {used(en[k])}" for k in en if k in other and used(other[k]) != used(en[k])]
    lacking = sum(k not in other for k in en)
    if lacking: print(f"{code}.json: {lacking} texts not translated yet (shown in English)")

for title, items in (("Missing in en.json", missing), ("Cached translations", cached), ("Stale keys", stale), ("Other languages", wrong)):
    if items:
        print(f"== {title} ({len(items)})")
        print("\n".join(items))
sys.exit(1 if missing or cached or stale or wrong else 0)
