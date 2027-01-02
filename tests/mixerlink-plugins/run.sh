#!/bin/bash
# Mac link, Audio Mixer: a plugin's settings on the sub Mac, with real Apple Audio Units: list, read, set, hostile commands,
# a plugin that hangs, a slot that is gone, limits, main and sub Macs on 3.0.8.
#   bash tests/mixerlink-plugins/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-mixerlink-plugins-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/mixerlink_plugins_test" \
  Sources/App/Engine/MixerLinkPlugins.swift Sources/App/Engine/MixerLinkLogic.swift Sources/App/Engine/ParametricEQ.swift Sources/App/Engine/AudioDelay.swift \
  tests/mixerlink-plugins/main.swift
"$OUT/mixerlink_plugins_test"
