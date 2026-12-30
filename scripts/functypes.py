"""2.9.5: typed fields of docs/api/functions.json, made from each entry's `params` text and name (used by
scripts/gen-functions.py: `--type` writes them, `--check` fails when one is missing or stale).

  args      [{name, type, optional, alt?, values?, min?, max?, step?, unit?, default?, format?}] — query parameters;
            type: input | number | enum | text | bool | file | duration
  category  Companion grouping: Transitions, Inputs, Overlays, Audio, Stinger, AUX, Replay, Recording, Streaming,
            HyperDeck, Videohub, PTZ, CCU, MultiView, Color, Rundown, ME 2, System
  state     paths of /api/state (and TCP STATE) that show the result, e.g. ["overlays"], ["inputs.*.muted"]
  since     first version with this typed entry ("2.9.4" = there in 2.9.4 or earlier)
  safe      false = dangerous on air (removes, resets, deletes, clears, panics, hangs up, loads over, test hooks);
            a module should ask before running it
"""
import re

PARAM_NAMES = ["Input", "Value", "Duration", "SelectedName", "SelectedIndex", "Player", "Device", "Mix", "Format",
               "Separator", "NumberFormat", "Value2"]
_SPLIT = re.compile(r"[,;]\s*(?=\[?(?:%s)\b)" % "|".join(PARAM_NAMES))
_RANGE = re.compile(r"^(-?\d+(?:\.\d+)?)\s*[–-]\s*(-?\d+(?:\.\d+)?)(?:\s*\((.+)\))?$")
_ENUM = re.compile(r"^[A-Za-z0-9#]+(?:\|[A-Za-z0-9#]+)+$")
FIXED_TYPES = {"Input": "input", "Duration": "duration", "SelectedIndex": "number", "SelectedName": "text",
               "Player": "number", "Device": "text", "Mix": "number", "Format": "text", "Separator": "text",
               "NumberFormat": "text"}


SECTION_CATEGORY = {
    "Transition": "Transitions", "Overlay": "Overlays", "Output & Recording": "Recording", "Streaming": "Streaming",
    "Audio": "Audio", "Audio Bus": "Audio", "Input": "Inputs", "Input Layers & Position": "Inputs",
    "Titles & Data": "Inputs", "Lists & Media": "Inputs", "Browser": "Inputs", "NDI/SRT/OMT": "Inputs",
    "MultiView": "MultiView", "Replay": "Replay", "Talent/Prompter": "System", "Scoreboard": "Inputs",
    "Rundown & Schedule": "Rundown", "ME 2": "ME 2", "Windows & UI": "System", "Remote": "System", "Test hooks": "System",
}
NAME_CATEGORY = [   # first match wins, before the section
    (r"(Set)?Stinger.*", "Stinger"),
    (r"SetOutput(\d.*|Source|Overlays)", "AUX"),
    (r"SetCC.*|Colou?rCorrection.*|SetLUT.*|ColorMatch.*", "Color"),
    (r"HyperDeck.*", "HyperDeck"),
    (r"Videohub.*", "Videohub"),
    (r"PTZ.*", "PTZ"),
    (r"CCU.*", "CCU"),
    (r"VirtualPTZ.*", "PTZ"),
]


def category(section, names):
    for pat, cat in NAME_CATEGORY:
        if all(re.fullmatch(pat, n, re.I) for n in names):
            return cat
    return SECTION_CATEGORY.get(section, "System")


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
        a = {"name": name, "type": "text", "optional": optional}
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
            if a["type"] == "number":
                a["step"] = 1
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
                vals = desc.split("|")
                a["type"] = "bool" if sorted(v.lower() for v in vals) == ["off", "on"] else "enum"
                a["values"] = vals
            elif desc == "ms":
                a["type"] = "duration"
            elif desc == "seconds":
                a["type"] = "number"
                a["unit"] = "s"
            elif desc in ("n", "number"):
                a["type"] = "number"
                a["step"] = 1
            else:
                a["type"] = "file" if re.search(r"\b(file|path)\b", desc, re.I) else "text"
                if desc:
                    a["format"] = desc
        out.append(a)
    return out


# function name (regex, case-insensitive, whole name) -> state paths
STATE_RULES = [
    (r"ME2(On|Off|OnOff|Follow|Own)|SetME(Name|2Transition|2AudioBus|2Stinger)|SetInputDestination", ["me2"]),
    (r"(Cut|Auto)Both", ["program", "preview", "me2"]),
    (r"MasterOverlay.*|MasterFadeToBlack", ["master"]),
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
    (r"Intercom.*", ["intercom"]),
    (r"PTZTrack.*", ["inputs.*.ptzTracking"]),
    (r"CCU(Set|Step|Bars|Detail|Knee|Scene)", ["ccu.cameras.*.values"]),
    (r"CCUAutoIris", ["ccu.cameras.*.autoIris"]),
    (r"CCUCall", ["ccu.cameras.*.calling"]),
    (r"CCUSelect", ["ccu.selected"]),
    (r"CCUPanelActive", ["ccu.panelActive"]),
    (r"CCUCoarse", ["ccu.coarse"]),
    (r"CCUSetCamera", ["ccu.cameras"]),
]

# dangerous on air: takes something away, resets or clears it, stops everything at once, or replaces a list
UNSAFE_RULES = [r"Quit", r".*Remove.*", r".*Reset.*", r".*Delete.*", r"Clear.*", r".*Panic", r".*HangUp",
                r".*ListLoad", r"HyperDeckStopAll", r"Relaunch.*"]
UNSAFE_SECTIONS = {"Test hooks"}


def state(names):
    out = []
    for n in names:
        for pat, paths in STATE_RULES:
            if re.fullmatch(pat, n, re.I):
                out += [p for p in paths if p not in out]
                break
    return out


def safe(section, names):
    if section in UNSAFE_SECTIONS:
        return False
    # case-sensitive: "Reset" is a word of its own, "Preset" is not one
    return not any(re.fullmatch(p, n) for p in UNSAFE_RULES for n in names)


def typed(entry, expand):
    names = expand(entry["name"])
    return {
        "args": args(entry["params"]),
        "category": category(entry["section"], names),
        "state": state(names),
        "since": entry.get("since") or "2.9.4",
        "safe": safe(entry["section"], names),
    }
