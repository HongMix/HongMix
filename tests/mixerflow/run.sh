#!/bin/bash
# The app's own AudioMixer, AudioRing and VideoSlot on a clock of the test: network sound by its time stamps with recorded arrivals (SRT, 1080p59.94
# H.264 + AAC), FTB on audio devices, the guests' return, headphone solo, ISO, restarts, lip sync of files.
#   bash tests/mixerflow/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-mixerflow-test}"
mkdir -p "$OUT"
E=Sources/App/Engine; I=$E/InputModel.swift
cc -std=gnu11 -O2 -ISources/Core -c Sources/Core/mc_audio_ring.c -o "$OUT/mc_audio_ring.o"
cc -std=gnu11 -O2 -ISources/Core $(pkg-config --cflags libswscale) -c Sources/Core/mc_pixel.c -o "$OUT/mc_pixel.o"
printf '#include <stdint.h>\nint mc_pic_trace_flag = 0;\nvoid mc_pic_trace_write(int kind, int64_t pts_us, int64_t a, int64_t b) {}\n' > "$OUT/trace_stub.c"
cc -std=gnu11 -O2 -c "$OUT/trace_stub.c" -o "$OUT/trace_stub.o"
{ echo 'import Foundation'
  sed -n '/^extension KeyedDecodingContainer {/,/^}/p; /^enum InputKind/,/^}/p; /^struct AudioFX:/,/^}/p; /^enum AudioBus {/,/^}/p; /^struct AudioParams {/,/^}/p' $I
  echo 'class InputSource { let id: UUID, kind: InputKind, audio = AudioRing(seconds: 2), video = VideoSlot(); var nameSnapshot = "", audioParams = AudioParams()'
  echo 'init(_ k: InputKind, id: UUID = UUID()) { kind = k; self.id = id; audioParams.gain = 1 }'
  sed -n '/^    var mixPrimed = false/,/^    let auChain = AUChainBox()/p' $I | sed '/^    func resetAudioDiagnostics() {/,/^    }/d'
  echo '}'
  # an output that shows a Delay
  echo 'final class SwitcherEngine { let audioMixer: AudioMixer; init(_ m: AudioMixer) { audioMixer = m }'
  echo 'static let silence = UnsafePointer(UnsafeMutablePointer<Float>.allocate(capacity: 96000)); func nextBlock() { delayGain.next() }'
  sed -n '/^    private func delayFeed(/,/^    }/p; /^    static let delayFollowsStripKey/p; /private var delayGain = OutputGains()/p' $E/SwitcherEngine.swift | sed -e 's/private func/func/' -e 's/@ObservationIgnored //'
  echo '}'
} > "$OUT/model_from_app.swift"
sed -e 's/private var routeActive/var routeActive/' -e 's/private(set) var monitoring/var monitoring/' -e 's/private let routeRings/let routeRings/' $E/AudioMixer.swift > "$OUT/AudioMixer.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -ISources/Core -import-objc-header Sources/Core/HongMix-Bridging-Header.h -o "$OUT/mixerflow_test" \
  "$OUT/AudioMixer.swift" "$OUT/model_from_app.swift" $E/{LiveSoundSync,AudioSends,DelayRules,MixEffects,AudioDSP,ParametricEQ,Denoiser,MediaBuffers,TitleInk,CanvasFormat,AudioDelay,AudioUnderflow}.swift \
  tests/mixerflow/{stubs,main}.swift "$OUT/mc_audio_ring.o" "$OUT/mc_pixel.o" "$OUT/trace_stub.o" $(pkg-config --libs libswscale libavutil)
"$OUT/mixerflow_test" tests/mixerflow
