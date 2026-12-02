#!/usr/bin/env python3
"""Resolve the 2.6.2 merge conflicts mechanically (pure merges, no follow-ups). Usage: resolve262.py <pr> (cwd = repo)."""
import re, sys
pr = sys.argv[1]
def resolve(path, picks):
    s = open(path).read()
    pat = re.compile(r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> pr' + pr + r'\n', re.S)
    it = iter(picks)
    s2, n = pat.subn(lambda m: next(it)(m.group(1), m.group(2)), s)
    assert n == len(picks), (path, n, len(picks))
    open(path, "w").write(s2)
both = lambda a, b: a + b
if pr == "52":
    resolve("Sources/App/Engine/APIFunctions.swift", [both])
    resolve("Sources/App/UI/OutputsSheet.swift", [lambda a, b: a + "        }\n    }\n}\n\n" + b])
elif pr == "53":
    resolve("Sources/App/Engine/AudioMixer.swift", [lambda a, b:
        "        case .camera, .stream, .ndi, .omt, .decklink, .screen, .browser, .audio: return true\n"
        "        case .media, .replay, .videoCue, .color, .image, .title, .photos, .pdfSlides, .virtualSet, .multiLayout, .clock: return false\n"])
    resolve("Sources/App/Engine/InputModel.swift", [both])
    resolve("Sources/App/UI/InputEditorSheet.swift", [
        lambda a, b: a + '        case omt = "OMT"\n', both,
        lambda a, b: a + '            case .omt: return .omt\n',
        lambda a, b: a + '        case .omt: return .omt\n',
        lambda a, b: a + '        case .omt: omtSection\n',
        lambda a, b: '        case .omt:\n            refreshOMT()\n' + a])
elif pr == "58":
    p = "scripts/build-cli.sh"; s = open(p).read()
    m = re.search(r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> pr58\n', s, re.S)
    head, theirs = m.group(1), m.group(2)
    omt = head[head.index('if [ -f ThirdParty/omt/libomt.dylib ]'):head.index('if [ "$HAVE_CEF" = 1 ]')]
    s = s[:m.start()] + theirs + s[m.end():]
    anchor = 'fi\ncodesign --force --sign "$SIGN_ID" "$BS" >>"$LOG" 2>&1\n'
    assert s.count(anchor) == 1
    open(p, "w").write(s.replace(anchor, anchor + omt))
elif pr == "64":
    p = "scripts/build-cli.sh"; s = open(p).read()
    m = re.search(r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> pr64\n', s, re.S)
    # keep main's OMT bundling (from #53), signed with the PR's SIGN_ID like everything else in #64
    head = m.group(1).replace('SIGN_ID="-"; APP_ENT=()\n', 'APP_ENT=()\n').replace('codesign --force --sign - ', 'codesign --force --sign "$SIGN_ID" ')
    open(p, "w").write(s[:m.start()] + head + s[m.end():])
elif pr in ("72", "70"):
    resolve("Sources/App/Engine/APIFunctions.swift", [both])     # new API cases side by side
elif pr == "68":
    import os
    resolve("Resources/en.json", [both])
    resolve("Sources/App/Engine/VideoCueLogic.swift", [lambda a, b: a +
        "    /// Cues GO passes over (their file failed the media check): never black on air for an unusable file.\n"
        "    var skip: (VideoCue) -> Bool = { _ in false }\n"])
    resolve("Sources/App/Engine/VideoCue.swift", [lambda a, b:
        b.split("    @Published var list")[0] + a.replace("        didSet {\n", "        didSet {\n            checkFiles()\n", 1)])
    resolve("Sources/App/UI/VideoCueWindow.swift", [lambda a, b:
        b.split("            if c.fadeIn > 0")[0] + a.split("\n", 1)[1]])
else:
    sys.exit(1)
