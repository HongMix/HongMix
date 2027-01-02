#!/bin/bash
# Texts the main Mac sends appear in the sub Mac's language.   bash tests/otherlanguage/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."; OUT="${1:-${TMPDIR:-/tmp}/hongmix-otherlanguage-test}"; mkdir -p "$OUT"; cp Resources/{en,nl,fr,es}.json "$OUT/"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/otherlanguage_test" Sources/App/Engine/Localization.swift tests/otherlanguage/main.swift
E=Sources/App/Engine; "$OUT/otherlanguage_test" $E/MixerLink.swift $E/ReplayHost.swift $E/PrompterLink.swift $E/TalentLink.swift $E/MacMedia.swift
