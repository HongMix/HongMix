#!/bin/bash
# Teleprompter and Talent Cue over the Mac link, as a loop: host and mirror in one program, commands and states as bytes.
#   bash tests/prompterlink/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-prompterlink-test}"
mkdir -p "$OUT"
E=Sources/App/Engine
swiftc -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/prompterlink_test" \
  $E/MacLinkAPI.swift $E/PrompterLogic.swift $E/Prompter.swift $E/PrompterLink.swift $E/TalentAccess.swift \
  $E/TalentTimer.swift $E/TalentCue.swift $E/TalentLink.swift tests/prompterlink/stubs.swift tests/prompterlink/main.swift
"$OUT/prompterlink_test"
