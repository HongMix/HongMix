#!/bin/bash
# Mac link, Audio Mixer, with the app's real classes: MixerHost on a SwitcherEngine that is never started ⇄ MixerMirror, through JSON.
# No window, no network, no device, its own home folder. Needs the C objects of a build (scripts/build-cli.sh debug); takes minutes to compile.
#   bash tests/mixerlink/loop.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-mixerloop-test}"
mkdir -p "$OUT/src"
TESTHOME="$(mktemp -d "$OUT/home.XXXXXX")"
SDK=$(xcrun --show-sdk-path); FF="$PWD/build/ffmpeg-lgpl"; O=build/cli/obj; BREW="$(brew --prefix)"; P=(); SONY=()
for d in "$(dirname "$(xcrun -f swiftc)")/../lib/swift/host/plugins" "$(dirname "$(xcrun -f swiftc)")/../local/lib/swift/host/plugins"; do [ -d "$d" ] && P+=(-plugin-path "$d"); done
C="$HOME/SDKs/CrSDK/RemoteCli/external/crsdk"
nm "$O/mc_sony.o" | grep -q "SCRSDK" && SONY=(-L"$C" -lCr_Core -Xlinker -rpath -Xlinker "$C")
sed 's/^@main$//' Sources/App/HongMixApp.swift > "$OUT/src/HongMixApp.swift"
cp tests/mixerlink/loop.swift "$OUT/src/main.swift"
# the app's MacLink, opened up so that the test's own can take its place
sed -e 's/final class MacLink:/class MacLink:/' -e 's/static let shared = MacLink()/static let shared: MacLink = TestLink()/' -e 's/    private init() {/    init() {/' \
  -e 's/@Published private(set) var connected/@Published var connected/' Sources/App/Engine/MacLink.swift > "$OUT/src/MacLink.swift"
OBJS=(); for f in "$O"/*.o; do [ "$(basename "$f")" = mc_web_host.o ] || OBJS+=("$f"); done
W=ThirdParty/cef/build/libcef_dll_wrapper/libcef_dll_wrapper.a; [ -f "$W" ] && OBJS+=("$W")      # linked, never loaded
FILES=(); while IFS= read -r f; do FILES+=("$f"); done < <(find Sources/App -name "*.swift" ! -name HongMixApp.swift ! -name MacLink.swift | sort)
nice swiftc -j 4 -swift-version 5 -Onone -sdk "$SDK" -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos14.0 -module-name HongMix \
  -import-objc-header Sources/Core/HongMix-Bridging-Header.h "${P[@]}" -ISources/Core -Xcc -I"$FF/include" "${FILES[@]}" "$OUT/src/MacLink.swift" "$OUT/src/HongMixApp.swift" "$OUT/src/main.swift" "${OBJS[@]}" \
  -L"$FF/lib" -lavformat -lavcodec -lavutil -lswscale -lswresample -lc++ -L"$BREW/opt/srt/lib" -lsrt -Xlinker -rpath -Xlinker "$BREW/opt/srt/lib" "${SONY[@]}" \
  -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation -framework AppKit -framework IOSurface \
  -Xlinker -rpath -Xlinker "$FF/lib" -o "$OUT/mixerlink_loop" > "$OUT/build.log" 2>&1 || { grep -E ": error:|^error|Undefined|^ld:|duplicate symbol" -A3 "$OUT/build.log" | head -30; exit 1; }
HOME="$TESTHOME" CFFIXED_USER_HOME="$TESTHOME" "$OUT/mixerlink_loop"
