"""2.9.5: typed fields of docs/api/functions.json, made from each entry's `params` text and name (used by
scripts/gen-functions.py: `--type` writes them, `--check` fails when one is missing or stale).

  args      [{name, type, required, alt?, values?, min?, max?, unit?, format?}] — query parameters of the call
  category  machine name of the section ("output-recording")
  state     paths of /api/state (and TCP STATE) that show the result, e.g. ["overlays"], ["inputs.*.muted"]
  since     first version with this typed entry ("2.9.4" = there in 2.9.4 or earlier)
  safe      true = cannot change what is on air (picture, sound, outputs): preview, snapshots, windows
"""
import re

PARAM_NAMES = ["Input", "Value", "Duration", "SelectedName", "SelectedIndex", "Player", "Device", "Mix", "Format",
               "Separator"]
_SPLIT = re.compile(r"[,;]\s*(?=\[?(?:%s)\b)" % "|".join(PARAM_NAMES))
_RANGE = re.compile(r"^(-?\d+(?:\.\d+)?)\s*[–-]\s*(-?\d+(?:\.\d+)?)(?:\s*\((.+)\))?$")
_ENUM = re.compile(r"^[A-Za-z0-9#]+(?:\|[A-Za-z0-9#]+)+$")
FIXED_TYPES = {"Input": "input", "Duration": "ms", "SelectedIndex": "int", "SelectedName": "string", "Player": "int",
               "Device": "device", "Mix": "int", "Format": "string", "Separator": "string"}


def category(section):
    return re.sub(r"[^a-z0-9]+", "-", section.lower()).strip("-")


def args(params):
    out = []
    text = params.strip()
    if not text:
        return out
    for tok in _SPLIT.split(text):
        tok = tok.strip().rstrip(",;").strip()
        if not tok:
            continue
        optional = tok.startswith("[") and tok.endswith("]")
        if optional:
            tok = tok[1:-1].strip()
        # "Input or Value=bus", "Player=n or Input=Video Cue", "SelectedName or SelectedIndex"
        alts = [a.strip() for a in re.split(r"\s+or\s+(?=(?:%s)\b)" % "|".join(PARAM_NAMES), tok)]
        first = alts[0]
        name, _, desc = first.partition("=")
        name = name.strip()
        if name not in PARAM_NAMES:
            name, desc = "Value", first          # free text with no parameter name: it is the Value
        a = {"name": name, "required": not optional}
        others = [x.partition("=")[0].strip() for x in alts[1:]]
        if others:
            a["alt"] = others
        desc = desc.strip()
        default = re.search(r"\(default ([^)]+)\)", desc)
        if default:
            a["default"] = default.group(1)
            desc = desc[:default.start()].strip()
        if name in FIXED_TYPES and name != "Value":
            a["type"] = FIXED_TYPES[name]
            if desc:
                a["format"] = desc
        else:
            m = _RANGE.match(desc)
            if m:
                a["type"] = "number"
                a["min"], a["max"] = float(m.group(1)), float(m.group(2))
                for k in ("min", "max"):
                    if a[k] == int(a[k]):
                        a[k] = int(a[k])
                if m.group(3):
                    a["unit"] = m.group(3)
            elif _ENUM.match(desc):
                a["type"] = "enum"
                a["values"] = desc.split("|")
            elif desc in ("ms", "seconds"):
                a["type"] = "number"
                a["unit"] = desc
            elif desc in ("n", "number"):
                a["type"] = "int"
            else:
                a["type"] = "string"
                if desc:
                    a["format"] = desc
        out.append(a)
    return out


# function name (regex, case-insensitive, whole name) -> state paths
STATE_RULES = [
    (r"(Cut|CutDirect|QuickPlay|Fade|Merge|Wipe|Slide|Fly|CrossZoom|Zoom|Transition\d|Stinger\d|SetFader)", ["program", "preview", "transitioning"]),
    (r"PreviewInput.*", ["preview"]),
    (r"ActiveInput", ["program"]),
    (r"SetTransition(Effect|Duration)\d", ["transitions"]),
    (r"SetStinger", ["stingers"]),
    (r"FadeToBlack", ["ftb"]),
    (r"OverlayInput.*", ["overlays"]),
    (r"(Start|Stop|StartStop)Recording", ["recording", "outputs"]),
    (r"(Start|Stop|StartStop)External", ["external", "outputs"]),
    (r"(Start|Stop|StartStop)MultiCorder", ["multiCorder"]),
    (r"(Start|Stop|StartStop)(Streaming|SRTOutput)", ["streaming", "streamConnected", "outputs"]),
    (r"SetOutput\d|SetOutputSource", ["aux"]),
    (r"Audio(On|Off)?", ["inputs.*.muted"]),
    (r"SetVolume(Fade)?", ["inputs.*.volume"]),
    (r"(Master|Bus[A-GX])Audio(On|Off)?|SetMasterVolume|SetBus[A-G]Volume|SetBusName", ["buses"]),
    (r"(Play|Pause|PlayPause|Restart)", ["inputs.*.playing"]),
    (r"Loop(On|Off)?", ["inputs.*.loop"]),
    (r"SetPosition", ["inputs.*.position"]),
    (r"SetInputName", ["inputs.*.name"]),
    (r"(AddInput|RemoveInput|MoveInput)", ["inputs"]),
    (r"VideoCue.*", ["videoCue", "videoCuePlayers"]),
    (r"MultiLayout.*", ["multiLayouts"]),
    (r"(Talent|TalentCue).*", ["talent"]),
    (r"(Start|Stop|StartStop)Captions", ["captions"]),
    (r"Replay(Start|Stop|StartStop)Recording", ["replayRecording"]),
    (r"HyperDeck.*", ["hyperdecks"]),
    (r"PTZTrack.*", ["inputs.*.ptzTracking"]),
]

SAFE_RULES = [r"PreviewInput.*", r"Snapshot(Input)?", r"AudioMixerShowHide", r"AudioPluginShow", r"AudioPluginManager",
              r"MIDILearn"]
SAFE_SECTIONS = {"Windows & UI"}


def state(names):
    out = []
    for n in names:
        for pat, paths in STATE_RULES:
            if re.fullmatch(pat, n, re.I):
                out += [p for p in paths if p not in out]
                break
    return out


def safe(section, names):
    if section in SAFE_SECTIONS:
        return True
    return all(any(re.fullmatch(p, n, re.I) for p in SAFE_RULES) for n in names)


def typed(entry, expand):
    names = expand(entry["name"])
    return {
        "args": args(entry["params"]),
        "category": category(entry["section"]),
        "state": state(names),
        "since": entry.get("since") or "2.9.4",
        "safe": safe(entry["section"], names),
    }
