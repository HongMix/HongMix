#!/bin/bash
# WebKit browser inputs: every way a page makes sound reaches the mixer (3.0.7). About 10 s, nothing is compiled.
set -uo pipefail; cd "$(dirname "$0")/../.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
S=Sources/App/Engine/CaptureInputs.swift; [ -f "${1:-}" ] && S=$1      # test-all.sh passes a folder
python3 - "$T/bridge.js" "$S" <<'P'
import sys,re
s=open(sys.argv[2]).read(); m=re.search(r'class BrowserAudioBridge.*?static let script = """\n(.*?)\n    """',s,re.S)
open(sys.argv[1],'w').write(m.group(1))
P
r=$(osascript -l JavaScript tests/webaudio/test.js "$T/bridge.js" "$T"); echo "$r"; echo "$r" | grep -q " 0 FAIL"
