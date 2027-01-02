#!/usr/bin/env python3
"""Generate docs/FUNCTIONS.md (Korean) and docs/FUNCTIONS.en.md (English) from docs/api/functions.json,
and check the list against the code.

  python3 scripts/gen-functions.py            # check + write both files
  python3 scripts/gen-functions.py --check    # check only (exit 1 on any problem)

The function names the code accepts are read from Sources/App/Engine/APIFunctions.swift (case labels of
`switch fn`, `fn == "…"`, the numbered / lettered families) and from the files it routes prefixes to
(Replay, Video Cue, MultiLayout, Guest Call, ToolViewer, Scripts, Videohub, HyperDeck, Prompter,
Remote Studio, PTZ). Every name must be covered by an entry (name or alias) and every entry must exist in
the code. Names in functions.json: `{A,B}` = alternatives, `1–8` = a number range, `[A–G]` = a letter range.
"""
import json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import functypes  # noqa: E402

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
APP = os.path.join(ROOT, "Sources", "App")
API = os.path.join(APP, "Engine", "APIFunctions.swift")
JSON = os.path.join(ROOT, "docs", "api", "functions.json")
OUT = {"ko": os.path.join(ROOT, "docs", "FUNCTIONS.md"), "en": os.path.join(ROOT, "docs", "FUNCTIONS.en.md")}

# prefix routed by APIProcessor.perform -> file holding its api(...) function
ROUTED_FILES = {
    "replay": "Engine/Replay.swift", "videocue": "Engine/VideoCue.swift", "multilayout": "Engine/MultiLayout.swift",
    "guestcall": "Engine/GuestCall.swift", "toolviewer": "UI/ToolViewer.swift", "script": "Engine/Scripts.swift",
    "videohub": "Engine/Videohub.swift", "hyperdeck": "Engine/HyperDeck.swift", "prompter": "Engine/Prompter.swift",
    "remotestudio": "Engine/RemoteLink.swift", "ptz": "Engine/PTZ.swift", "ccu": "Engine/CCUAPI.swift", "audioplayer": "Engine/AudioPlayer.swift",
    "intercom": "Engine/Intercom.swift", "virtualptz": "Engine/VirtualPTZ.swift", "macro": "Engine/MacroPanel.swift", "telestrator": "Engine/Telestrator.swift",
}

SECTIONS = [  # (key, English heading, Korean heading)
    ("Transition", "Transition", "전환 (Transition)"),
    ("Overlay", "Overlay", "오버레이 (Overlay)"),
    ("Output & Recording", "Output & Recording", "출력 · 녹화 (Output & Recording)"),
    ("Streaming", "Streaming", "송출 (Streaming)"),
    ("Audio", "Audio", "오디오 (Audio)"),
    ("Audio Bus", "Audio Bus", "오디오 버스 (Audio Bus)"),
    ("Input", "Input", "입력 (Input)"),
    ("Input Layers & Position", "Input Layers & Position", "레이어 · 위치 (Input Layers & Position)"),
    ("Titles & Data", "Titles, Data, Clocks & Captions", "타이틀 · 데이터 · 시계 · 자막 (Titles & Data)"),
    ("Lists & Media", "Lists, Media & Video Cue", "목록 · 미디어 · Video Cue (Lists & Media)"),
    ("Browser", "Browser", "웹 브라우저 (Browser)"),
    ("NDI/SRT/OMT", "NDI / SRT / OMT", "NDI / SRT / OMT"),
    ("MultiView", "MultiView, Monitors & MultiLayout", "멀티뷰 · 모니터 · MultiLayout (MultiView)"),
    ("ME 2", "ME 2 & Master Overlays", "ME 2 · Master Overlay"),
    ("Replay", "Replay", "리플레이 (Replay)"),
    ("Talent/Prompter", "Talent Cue & Prompter", "Talent Cue · 프롬프터 (Talent/Prompter)"),
    ("Scoreboard", "Scoreboard", "스코어보드 (Scoreboard)"),
    ("Rundown & Schedule", "Rundown, Schedule & Scripts", "런다운 · 예약 · 스크립트 (Rundown & Schedule)"),
    ("Windows & UI", "Windows & UI", "창 · 화면 (Windows & UI)"),
    ("Remote", "Remote Guests, Remote Studio & Devices (PTZ, HyperDeck, Videohub, MIDI)",
     "원격 게스트 · Remote Studio · 장비 (PTZ, HyperDeck, Videohub, MIDI)"),
    ("Test hooks", "Test hooks", "시험용 함수 (Test hooks)"),
]
SECTION_KEYS = [s[0] for s in SECTIONS]

# display names for APIProcessor.unsupportedPrefixes
UNSUPPORTED_NAMES = {
    "script": "Script…", "playlist": "PlayList…", "nextplaylist": "NextPlayList", "previousplaylist": "PreviousPlayList",
    "selectplaylist": "SelectPlayList", "startplaylist": "StartPlayList", "stopplaylist": "StopPlayList",
    "videocall": "VideoCall…", "listplayout": "ListPlayOut", "listexport": "ListExport", "listshowhide": "ListShowHide",
    "audioplugin": "AudioPlugin…", "busaaudioplugin": "BusAAudioPlugin…", "busbaudioplugin": "BusBAudioPlugin…",
    "busxaudioplugin": "BusXAudioPlugin…", "masteraudioplugin": "MasterAudioPlugin…", "ndicommand": "NDICommand",
    "ndistartrecording": "NDIStartRecording", "ndistoprecording": "NDIStopRecording",
    "previewoverlayinput": "PreviewOverlayInput…", "setdynamicinput": "SetDynamicInput…", "selectcategory": "SelectCategory",
    "setpictureeffect": "SetPictureEffect…", "setpicturetransition": "SetPictureTransition", "videodelay": "VideoDelay…",
    "savevideodelay": "SaveVideoDelay", "autoplayfirst": "AutoPlayFirst…", "autoplaynext": "AutoPlayNext…",
    "audiochannelmatrix": "AudioChannelMatrix…", "setvolumechannelmixer": "SetVolumeChannelMixer",
    "colourcorrectionauto": "ColourCorrectionAuto", "inputpreview": "InputPreview…", "waitforcompletion": "WaitForCompletion",
    "livepause": "LivePause…", "liveplaypause": "LivePlayPause", "keypress": "KeyPress", "lastpreset": "LastPreset",
    "openpreset": "OpenPreset", "savepreset": "SavePreset", "writedurationtorecordinglog": "WriteDurationToRecordingLog",
}

# ---------------------------------------------------------------- reading the code

def code_only(line):
    """The line without its // comment and with string contents emptied (for brace / colon counting)."""
    out, i, ins = [], 0, False
    while i < len(line):
        c = line[i]
        if ins:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                ins = False
                out.append(c)
        else:
            if c == '"':
                ins = True
                out.append(c)
            elif line.startswith("//", i):
                break
            else:
                out.append(c)
        i += 1
    return "".join(out)


def comment_free(line):
    """The line without its // comment (strings kept)."""
    i, ins = 0, False
    while i < len(line):
        c = line[i]
        if ins:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                ins = False
        elif c == '"':
            ins = True
        elif line.startswith("//", i):
            return line[:i]
        i += 1
    return line


def fn_case_labels(lines):
    """String literals of `case` labels that belong directly to a `switch fn`."""
    labels, stack, depth = set(), [], 0
    pending = False
    for raw in lines:
        code = code_only(raw)
        text = comment_free(raw)
        if pending:
            labels.update(re.findall(r'"([^"\\]*)"', text))
            if ":" in code:
                pending = False
        elif re.match(r"\s*case\s", code) and " where " not in code and stack and stack[-1][1] == depth - 1 and stack[-1][0] == "fn":
            labels.update(re.findall(r'"([^"\\]*)"', text.split(":")[0] if ":" in code else text))
            if ":" not in code:
                pending = True
        m = re.search(r"\bswitch\s+(.+?)\s*\{", code)
        if m:
            stack.append((m.group(1).strip(), depth))
        depth += code.count("{") - code.count("}")
        while stack and depth <= stack[-1][1]:
            stack.pop()
    return labels


def func_body(lines, pattern):
    for i, l in enumerate(lines):
        if re.search(pattern, l):
            d, started = 0, False
            for j in range(i, len(lines)):
                c = code_only(lines[j])
                d += c.count("{") - c.count("}")
                started = started or "{" in c
                if started and d <= 0:
                    return lines[i:j + 1]
    return []


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def code_names():
    src = read(API)
    lines = src.split("\n")
    perform = func_body(lines, r"static func perform\(_ function")
    names = set(fn_case_labels(perform))
    names |= set(re.findall(r'\bfn == "([a-z0-9]+)"', "\n".join(perform)))
    # answered before perform (this Mac's own requests only, never triggers or rundowns)
    names |= set(re.findall(r'function\.lowercased\(\) == "([a-z0-9]+)"', "\n".join(func_body(lines, r"static func performRemote\("))))
    # numbered families: numberSuffix(fn, "transition") -> transition1…4 (setoutput: n >= 2)
    m = re.search(r"guard rest.count == 1, let n = (?:Int|apiInt)\(rest\), \((\d+)\.\.\.(\d+)\)\.contains\(n\)", src)
    lo, hi = int(m.group(1)), int(m.group(2))
    for p, rest in re.findall(r'numberSuffix\(fn, "([a-z]+)"\)(, n >= \d+)?', src):
        start = int(re.search(r"\d+", rest).group()) if rest else lo
        names |= {f"{p}{n}" for n in range(start, hi + 1)}
    # transitions by effect name (all TransitionType labels / raw values except dip)
    sw = read(os.path.join(APP, "Engine", "SwitcherEngine.swift")) + read(os.path.join(APP, "Engine", "MixEffects.swift"))
    enum = re.search(r"enum TransitionType[^{]*\{(.*?)\n\}", sw, re.S).group(1)
    for case, label in re.findall(r'case \.(\w+): return "(\w+)"', enum.split("var shaderCode")[0]):
        if case != "dip":
            names.add(label.lower())
    overlay_count = int(re.search(r"static let overlayCount = (\d+)", sw).group(1))
    # overlays: OverlayInputN + tail
    ov = src[src.index('if fn.hasPrefix("overlayinput")'):]
    ov = ov[:ov.index("return nil\n        }")]
    tails = re.findall(r'case ([^:]+):', ov)
    tails = [t for c in tails for t in re.findall(r'"([a-z]*)"', c)]
    names |= {f"overlayinput{n}{t}" for n in range(1, overlay_count + 1) for t in tails}
    # audio buses: Bus{A…G,X}<tail>, SetBus{A…G}Volume
    model = read(os.path.join(APP, "Engine", "InputModel.swift"))
    letters = [l.lower() for l in re.search(r"static let aux = \[([^\]]+)\]", model).group(1).replace('"', "").split(", ")]
    bus = func_body(lines, r"private static func busFunction")
    bt = fn_case_labels([l.replace("switch tail", "switch fn") for l in bus])
    names |= {f"bus{l}{t}" for l in letters + ["x"] for t in bt}
    if 'fn.hasPrefix("setbus"), fn.hasSuffix("volume")' in src:
        names |= {f"setbus{l}volume" for l in letters}
    # routed prefixes
    routed = [p for p in dict.fromkeys(re.findall(r'fn\.hasPrefix\("([a-z]+)"\)', "\n".join(perform))) if p != "overlayinput"]
    for p in routed:
        if p not in ROUTED_FILES:
            sys.exit(f"gen-functions: prefix '{p}' is routed in APIFunctions.swift but not listed in ROUTED_FILES")
        sub = read(os.path.join(APP, ROUTED_FILES[p])).split("\n")
        body = func_body(sub, r"func (api|remoteStudioAPI)\(")
        found = {n for n in fn_case_labels(body) if n.startswith(p)}
        found |= set(re.findall(rf'fn == "({p}[a-z0-9]*)"', "\n".join(sub)))
        if p == "replay":
            mx = int(re.search(r"static let maxCameras = (\d+)", "\n".join(sub)).group(1))
            for c in re.findall(r'(?:cam)?\("(replay[ab]?camera)"', "\n".join(body)):
                found |= {f"{c}{n}" for n in range(1, mx + 1)}
        names |= found
    # ME 2, Master Overlays, Master FTB (MixEffectsAPI.perform runs before the routed prefixes)
    mx = read(os.path.join(APP, "Engine", "MixEffectsAPI.swift"))
    names |= set(fn_case_labels(func_body(mx.split("\n"), r"static func perform\(")))
    mo = int(re.search(r"struct MasterState[^{]*\{.*?static let overlayCount = (\d+)", sw, re.S).group(1))
    names |= {f"masteroverlay{c}{t}" for c in range(1, mo + 1) for t in ("", "in", "out", "off")}
    names.discard("")
    local_only = set(re.findall(r'"([a-z0-9]+)"', re.search(r"static let localOnly: Set<String> = \[(.*?)\]", src, re.S).group(1)))
    unsupported = re.findall(r'"([a-z]+)"', re.search(r"static let unsupportedPrefixes = \[(.*?)\]", src, re.S).group(1))
    return names, local_only, unsupported, routed

# ---------------------------------------------------------------- reading the list

def expand(name):
    m = re.search(r"\{([^}]*)\}", name)
    if m:
        return [x for alt in m.group(1).split(",") for x in expand(name[:m.start()] + alt + name[m.end():])]
    m = re.search(r"(\d+)–(\d+)", name)
    if m:
        return [x for n in range(int(m.group(1)), int(m.group(2)) + 1) for x in expand(name[:m.start()] + str(n) + name[m.end():])]
    m = re.search(r"\[([A-Z])–([A-Z])\]", name)
    if m:
        return [x for c in range(ord(m.group(1)), ord(m.group(2)) + 1) for x in expand(name[:m.start()] + chr(c) + name[m.end():])]
    return [name]


def display(name):
    """`SetCCGain{R,G,B,RGB}` -> `SetCCGainR/G/B/RGB`; `{Fade,Merge}` -> `Fade / Merge`."""
    m = re.search(r"\{([^}]*)\}", name)
    if not m:
        return name
    alts = m.group(1).split(",")
    if m.start() == 0 and m.end() == len(name):
        return " / ".join(alts)
    return name[:m.start()] + "/".join(alts) + name[m.end():]

# ---------------------------------------------------------------- checks

def check(entries, names, local_only, unsupported, routed):
    problems = []
    covered = {}
    for e in entries:
        for k in ("name", "section", "params", "en", "ko", "aliases", "scope", "hongmix_extension"):
            if k not in e:
                problems.append(f"entry {e.get('name')}: missing '{k}'")
        if e.get("section") not in SECTION_KEYS:
            problems.append(f"entry {e['name']}: unknown section '{e.get('section')}'")
        own = expand(e["name"]) + [x for a in e.get("aliases", []) for x in expand(a)]
        for n in own:
            low = n.lower()
            if low in covered:
                problems.append(f"{n}: listed twice ({covered[low]} and {e['name']})")
            covered[low] = e["name"]
            if low not in names:
                problems.append(f"{n} (entry {e['name']}): not found in the code")
        want = "this Mac only" if all(n.lower() in local_only for n in own) else "all"
        if any(n.lower() in local_only for n in own) and want == "all":
            problems.append(f"entry {e['name']}: mixes this-Mac-only and remote names")
        if e.get("scope") != want:
            problems.append(f"entry {e['name']}: scope should be '{want}'")
    for n in sorted(names - set(covered)):
        problems.append(f"{n}: in the code but not covered by any entry or alias")
    for p in unsupported:
        if p not in UNSUPPORTED_NAMES:
            problems.append(f"unsupported prefix '{p}': add a display name to UNSUPPORTED_NAMES")
    return problems, covered

# ---------------------------------------------------------------- writing

TEXT = {
    "ko": {
        "title": "# HongMix 제어 함수 설명서",
        "other": "> English: [FUNCTIONS.en.md](FUNCTIONS.en.md) · 이 파일은 `scripts/gen-functions.py`가 `docs/api/functions.json`에서 만듭니다. 직접 고치지 말고 JSON을 고친 뒤 스크립트를 실행하세요.",
        "intro": [
            "HongMix는 HTTP(`http://<IP>:8088/api/?Function=이름&Input=…&Value=…`)와 TCP 8099(`FUNCTION 이름 Input=…&Value=…`)로 제어합니다. 함수 이름과 파라미터 이름(Input, Value, Duration, SelectedName, SelectedIndex)은 널리 쓰이는 스위처 Web/TCP API 형식을 따르므로, 그 형식에 맞춘 Companion·Stream Deck 버튼과 스크립트를 IP만 바꿔서 쓸 수 있습니다. 같은 맥에서는 `localhost`를 씁니다. 웹 페이지(웹 리모트, 탤리 등)는 [설명서 13장](manual/ko/13-external-control.md)을 보세요.",
            "",
            "**공통 규칙**",
            "",
            "- 함수 이름은 대소문자를 가리지 않습니다 (`cut` = `Cut`).",
            "- `Input`에는 입력 번호(1부터), 입력 이름, 또는 key(UUID)를 넣을 수 있습니다.",
            "- 표의 `[ ]`는 생략할 수 있는 파라미터입니다. 함수 이름의 `1–8`은 번호 하나, `[A–G]`는 글자 하나를 뜻합니다 (예: `OverlayInput3In`, `BusCAudio`). `A/B`는 그중 하나입니다.",
            "- <sup>HM</sup> 표시는 HongMix가 더한 함수입니다 (공통 형식에는 없음).",
            "- 다른 기기에서 부를 때: 파일을 읽는 주소(BrowserNavigate, DataSourceAdd)는 http(s)만, Snapshot 파일은 `~/Pictures/HongMix` 안의 이름만 받습니다. 시험용 함수 중 일부는 이 맥에서만 부를 수 있습니다 (맨 아래 부록).",
            "",
            "**응답**",
            "",
            "- 성공: HTTP는 `Function completed successfully.`, TCP는 `FUNCTION OK 이름`.",
            "- 실패: HTTP는 500과 메시지, TCP는 `FUNCTION ER 메시지`.",
            "- 일부러 구현하지 않은 함수는 `Not supported in HongMix: 이름`, 없는 함수는 `Function not found: 이름`으로 답합니다.",
            "- `Function` 없이 `/api`를 열면 상태 XML을 돌려줍니다.",
            "",
            "**상태 XML**",
            "",
            "상태 XML에는 SRT 입력마다 `<inputSrtStats>`가 들어갑니다. `number`, `connected`, `mode`, `rttMs`, `lossPercent`, `lost`, `retransmitted`, `dropped`, `recentDrops`, `rateMbps`, `bufferMs`, `latencyMs`, `recommendedLatencyMs` 속성을 제공하며 상대 주소와 암호는 노출하지 않습니다.",
            "",
            "HongMix가 더하는 블록: `<hmVideoCue>`(큐 목록·선택·재생 중), `<hmMultiLayout>`(장면·상자), `<hmOutputs>`(모든 출력과 소스), `<dataSources>`, `<schedule>`, `<hmCaptions>`, `<hmReplay>`, `<hmReplayDelay>`(채널 A·B 단순 지연), 그리고 옵션을 켜면 HyperDeck·Videohub 상태.",
            "",
            "**TCP 8099 명령**",
            "",
            "| 명령 | 응답 |",
            "|---|---|",
            "| `FUNCTION 이름 쿼리` | `FUNCTION OK 이름` / `FUNCTION ER 메시지` |",
            "| `XML` | `XML <바이트 수>` 다음에 XML 본문 |",
            "| `XMLTEXT vmix/inputs/input[1]/@title` | `XMLTEXT OK 값` |",
            "| `TALLY` | `TALLY OK 0121…` (입력마다 한 자리: 0 꺼짐, 1 Output, 2 Preview) |",
            "| `SUBSCRIBE TALLY` / `SUBSCRIBE ACTS` (`UNSUBSCRIBE`) | 변경이 생길 때마다 TALLY 또는 ACTS 줄을 보냄 |",
            "| `ACTS Input 1` | `ACTS OK Input 1 1` |",
            "| `QUIT` | 연결 종료 |",
        ],
        "coverage": "## 함수 수",
        "cov_head": "| 범주 | 항목 | 부를 수 있는 이름 | 그중 HongMix 전용 |",
        "total": "합계",
        "cols": "| 함수 | 파라미터 | 동작 |",
        "also": "같은 함수",
        "notsup": "## 지원하지 않는 함수",
        "notsup_intro": "아래 함수(이름이 이렇게 시작하는 것)는 공통 형식에는 있지만 HongMix가 일부러 구현하지 않았고 `Not supported in HongMix: 이름`으로 답합니다. 리플레이 함수 중 위 표에 없는 것도 같은 답을 합니다.",
        "except": "구현된 것 제외",
        "shadow": "{n}은 코드의 미지원 목록에 있지만 위 스크립트 함수가 먼저 받습니다. 표에 없는 스크립트 함수는 `Unknown function`으로 답합니다.",
        "hooks": "## 부록: 시험용 함수 (Test hooks)",
        "hooks_intro": "개발·스크린샷용 함수입니다. 방송 중에는 쓰지 마세요. '이 맥만'인 함수는 다른 기기에서 부르면 `Only from this Mac`으로 거절합니다.",
        "hooks_cols": "| 함수 | 파라미터 | 동작 | 부를 수 있는 곳 |",
        "scope": {"all": "모든 기기", "this Mac only": "이 맥만"},
    },
    "en": {
        "title": "# HongMix function reference",
        "other": "> 한국어: [FUNCTIONS.md](FUNCTIONS.md) · Generated by `scripts/gen-functions.py` from `docs/api/functions.json`. Don't edit this file; edit the JSON and run the script.",
        "intro": [
            "HongMix is controlled over HTTP (`http://<IP>:8088/api/?Function=Name&Input=…&Value=…`) and TCP 8099 (`FUNCTION Name Input=…&Value=…`). Function and parameter names (Input, Value, Duration, SelectedName, SelectedIndex) follow the widely used switcher Web/TCP API format, so Companion and Stream Deck buttons and scripts made for that format work by changing only the address. On the same Mac use `localhost`. For the web pages (web remote, tally …) see [manual chapter 13](manual/en/13-external-control.md).",
            "",
            "**Common rules**",
            "",
            "- Function names are not case-sensitive (`cut` = `Cut`).",
            "- `Input` takes an input number (from 1), an input name, or its key (UUID).",
            "- `[ ]` in the tables marks an optional parameter. In a function name `1–8` stands for one number and `[A–G]` for one letter (e.g. `OverlayInput3In`, `BusCAudio`); `A/B` means either.",
            "- <sup>HM</sup> marks a function HongMix adds beyond the common format.",
            "- From another device: addresses that load something (BrowserNavigate, DataSourceAdd) must be http(s), and Snapshot takes only a file name in `~/Pictures/HongMix`. Some test hooks work only from this Mac (appendix).",
            "",
            "**Responses**",
            "",
            "- Success: HTTP `Function completed successfully.`, TCP `FUNCTION OK Name`.",
            "- Failure: HTTP 500 with the message, TCP `FUNCTION ER message`.",
            "- Functions left out on purpose answer `Not supported in HongMix: Name`; unknown names answer `Function not found: Name`.",
            "- `/api` without `Function` returns the XML state.",
            "",
            "**XML state**",
            "",
            "The XML state has an `<inputSrtStats>` element for every SRT input with the attributes `number`, `connected`, `mode`, `rttMs`, `lossPercent`, `lost`, `retransmitted`, `dropped`, `recentDrops`, `rateMbps`, `bufferMs`, `latencyMs` and `recommendedLatencyMs`. The peer address and passphrase are never included.",
            "",
            "HongMix adds: `<hmVideoCue>` (cue list, selected and live cue), `<hmMultiLayout>` (scenes and boxes), `<hmOutputs>` (every output and its source), `<dataSources>`, `<schedule>`, `<hmCaptions>`, `<hmReplay>`, `<hmReplayDelay>` (Simple Delay per channel A/B), and with their options on the HyperDeck and Videohub state.",
            "",
            "**TCP 8099 commands**",
            "",
            "| Command | Answer |",
            "|---|---|",
            "| `FUNCTION Name query` | `FUNCTION OK Name` / `FUNCTION ER message` |",
            "| `XML` | `XML <byte count>` followed by the XML |",
            "| `XMLTEXT vmix/inputs/input[1]/@title` | `XMLTEXT OK value` |",
            "| `TALLY` | `TALLY OK 0121…` (one digit per input: 0 off, 1 Program, 2 Preview) |",
            "| `SUBSCRIBE TALLY` / `SUBSCRIBE ACTS` (`UNSUBSCRIBE`) | sends a TALLY or ACTS line on every change |",
            "| `ACTS Input 1` | `ACTS OK Input 1 1` |",
            "| `QUIT` | closes the connection |",
        ],
        "coverage": "## Function count",
        "cov_head": "| Section | Entries | Callable names | HongMix-only |",
        "total": "Total",
        "cols": "| Function | Parameters | What it does |",
        "also": "also",
        "notsup": "## Not supported",
        "notsup_intro": "These functions (names starting like this) exist in the common format but are left out of HongMix on purpose and answer `Not supported in HongMix: Name`. Replay functions not in the table above answer the same.",
        "except": "except (implemented)",
        "shadow": "{n} is in the code's unsupported list, but the script functions above take these names first; script functions not in the table answer `Unknown function`.",
        "hooks": "## Appendix: Test hooks",
        "hooks_intro": "For development and screenshots; don't use them on air. Functions marked “this Mac only” answer `Only from this Mac` when called from another device.",
        "hooks_cols": "| Function | Parameters | What it does | Callable from |",
        "scope": {"all": "any device", "this Mac only": "this Mac only"},
    },
}


def cell(s):
    return s.replace("|", "\\|")


def name_cell(e, lang):
    s = "`" + display(e["name"]) + "`"
    if e["hongmix_extension"]:
        s += " <sup>HM</sup>"
    if e["aliases"]:
        s += "<br>" + TEXT[lang]["also"] + ": " + ", ".join("`" + display(a) + "`" for a in e["aliases"])
    return s


def anchor(h):
    h = re.sub(r"[*`]", "", h).strip().lower()
    h = re.sub(r"[^\w\- ]", "", h)
    return h.replace(" ", "-")


def render(lang, entries, names, unsupported, routed):
    t = TEXT[lang]
    head = {k: (en if lang == "en" else ko) for k, en, ko in SECTIONS}
    out = [t["title"], "", t["other"], ""] + t["intro"] + ["", t["coverage"], "", t["cov_head"], "|---|---:|---:|---:|"]
    tot = [0, 0, 0]
    for k in SECTION_KEYS:
        es = [e for e in entries if e["section"] == k]
        n = sum(len(expand(e["name"])) + sum(len(expand(a)) for a in e["aliases"]) for e in es)
        hm = sum(len(expand(e["name"])) + sum(len(expand(a)) for a in e["aliases"]) for e in es if e["hongmix_extension"])
        tot = [tot[0] + len(es), tot[1] + n, tot[2] + hm]
        title = head[k] if k != "Test hooks" else t["hooks"][3:]
        out.append(f"| [{head[k]}](#{anchor(title)}) | {len(es)} | {n} | {hm} |")
    out.append(f"| **{t['total']}** | **{tot[0]}** | **{tot[1]}** | **{tot[2]}** |")
    for k in SECTION_KEYS:
        if k == "Test hooks":
            continue
        out += ["", "## " + head[k], "", t["cols"], "|---|---|---|"]
        for e in entries:
            if e["section"] == k:
                out.append(f"| {name_cell(e, lang)} | {cell(e['params']) if e['params'] else ''} | {cell(e[lang])} |")
    # not supported
    out += ["", t["notsup"], "", t["notsup_intro"], ""]
    shadowed = []
    for p in unsupported:
        if any(p.startswith(r) for r in routed):
            shadowed.append(UNSUPPORTED_NAMES[p])
            continue
        impl = sorted(n for n in names if n.startswith(p))
        line = "- `" + UNSUPPORTED_NAMES[p] + "`"
        if impl:
            cov = []
            for e in entries:
                for x in [e["name"]] + e["aliases"]:
                    if any(c.lower() in impl for c in expand(x)) and display(x) not in cov:
                        cov.append(display(x))
            line += f" ({t['except']}: " + ", ".join("`" + c + "`" for c in cov) + ")"
        out.append(line)
    for s in shadowed:
        out += ["", t["shadow"].format(n="`" + s + "`")]
    # test hooks
    out += ["", t["hooks"], "", t["hooks_intro"], "", t["hooks_cols"], "|---|---|---|---|"]
    for e in entries:
        if e["section"] == "Test hooks":
            out.append(f"| {name_cell(e, lang)} | {cell(e['params']) if e['params'] else ''} | {cell(e[lang])} | {t['scope'][e['scope']]} |")
    return "\n".join(out) + "\n"


def main():
    entries = json.loads(read(JSON))
    if "--type" in sys.argv:   # 2.9.5: (re)write the typed fields from params / name (scripts/functypes.py)
        for e in entries:
            e.update(functypes.typed(e, expand))
        with open(JSON, "w", encoding="utf-8") as f:
            f.write(json.dumps(entries, ensure_ascii=False, indent=1) + "\n")
        print(f"gen-functions: typed {len(entries)} entries")
    names, local_only, unsupported, routed = code_names()
    problems, covered = check(entries, names, local_only, unsupported, routed)
    for e in entries:          # typed fields present and in step with params (functions.json parity)
        want = functypes.typed(e, expand)
        for k, v in want.items():
            if k == "since":
                if not re.fullmatch(r"\d+\.\d+\.\d+", str(e.get(k, ""))):
                    problems.append(f"entry {e['name']}: 'since' missing or not a version")
            elif e.get(k) != v:
                problems.append(f"entry {e['name']}: '{k}' is stale (run scripts/gen-functions.py --type)")
    # a feature missing here makes its Companion key do nothing
    features = re.findall(r'Feature\(id: "(\w+)"', read(os.path.join(APP, "Engine", "FeatureCatalog.swift")))
    for e in entries:
        if e["name"] in ("FeatureOn", "FeatureOpen") and e["args"][0].get("values") != features:
            problems.append(f"entry {e['name']}: Value is not the list of FeatureCatalog.swift")
    if problems:
        print(f"gen-functions: {len(problems)} problem(s)")
        for p in problems:
            print("  " + p)
        sys.exit(1)
    print(f"gen-functions: {len(entries)} entries cover all {len(names)} function names in the code (0 uncovered)")
    if "--check" in sys.argv:
        return
    for lang, path in OUT.items():
        with open(path, "w", encoding="utf-8") as f:
            f.write(render(lang, entries, names, unsupported, routed))
        print("wrote", os.path.relpath(path, ROOT))


if __name__ == "__main__":
    main()
