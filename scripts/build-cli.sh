#!/bin/bash
# Xcode 없이 Command Line Tools만으로 HongMix.app 빌드 (Apple Silicon)
#   bash scripts/build-cli.sh [release|debug]   (default: release)
# 결과: build/cli/HongMix.app, 로그: build/logs/cli-build.log, 오류 요약: build/logs/errors.txt
cd "$(dirname "$0")/.."
if ! command -v brew >/dev/null 2>&1; then
  for p in "$HOME/.homebrew/bin/brew" /opt/homebrew/bin/brew /usr/local/bin/brew; do
    [ -x "$p" ] && eval "$("$p" shellenv)" && break
  done
fi
BREW="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
# FFmpeg with SRT: Homebrew's "ffmpeg-full" (keg-only) if installed, else "ffmpeg"
# Prefer the LGPL build (scripts/build-ffmpeg-lgpl.sh) — no GPL parts, so the app can be distributed with NDI.
FF="$PWD/build/ffmpeg-lgpl"
[ -d "$FF/include/libavformat" ] || FF="$BREW/opt/ffmpeg-full"
[ -d "$FF/include/libavformat" ] || FF="$BREW/opt/ffmpeg"
[ -d "$FF/include/libavformat" ] || FF="$BREW"
# Signing identity: ad-hoc by default. A fixed certificate (HONGMIX_SIGN_ID="Apple Development: …") keeps
# macOS privacy permissions (Downloads, camera, microphone, screen) across rebuilds; ad-hoc gets a new
# identity every build, so macOS asks again and file reads at launch wait for the answer.
SIGN_ID="${HONGMIX_SIGN_ID:--}"
# The LGPL FFmpeg dylibs carry absolute install names (their build folder). If the project folder was
# moved or renamed, point them at the current location again (and re-sign: arm64 requires a valid signature).
if [ "$FF" = "$PWD/build/ffmpeg-lgpl" ]; then
  for d in "$FF"/lib/lib*.dylib; do
    [ -L "$d" ] && continue
    id="$(otool -D "$d" | tail -1)"
    changed=0
    case "$id" in "$FF/lib/"*) ;; *) install_name_tool -id "$FF/lib/$(basename "$id")" "$d" 2>/dev/null; changed=1 ;; esac
    for dep in $(otool -L "$d" | awk 'NR>1 && (/\/build\/ffmpeg-lgpl\/lib\// || /\/HongMix-ffmpeg-[^\/]*\/lib\//){print $1}'); do
      case "$dep" in "$FF/lib/"*) ;; *) install_name_tool -change "$dep" "$FF/lib/$(basename "$dep")" "$d" 2>/dev/null; changed=1 ;; esac
    done
    [ "$changed" = 1 ] && codesign --force --sign "$SIGN_ID" "$d" 2>/dev/null && echo "  FFmpeg 경로 갱신: $(basename "$d")"
  done
fi
# @State is avoided in the sources (see UI/ViewState.swift), so the default SDK works without Xcode.
SDK="$(xcrun --show-sdk-path 2>/dev/null)"
echo "SDK: $SDK"
# English UI: every Korean L("…") key must have a translation (build fails otherwise)
python3 -I scripts/check-i18n.py || { echo "BUILD FAILED — 영문 번역 누락 (scripts/check-i18n.py 결과 참고)"; exit 1; }
echo "FFmpeg: $FF"
[ "$FF" = "$PWD/build/ffmpeg-lgpl" ] || echo "  ⚠︎ 개발용 FFmpeg($FF) 사용 중 — 배포용은 scripts/build-ffmpeg-lgpl.sh 로 LGPL 빌드를 쓰세요 (make-dmg.sh는 GPL이면 중단)"
# Swift macro plugins (SwiftUI's @State etc. are macros in recent SDKs)
PLUGIN_ARGS=()
for d in "$SDK/usr/lib/swift/host/plugins" \
         "$(dirname "$(xcrun -f swiftc 2>/dev/null)")/../lib/swift/host/plugins" \
         "$(dirname "$(xcrun -f swiftc 2>/dev/null)")/../local/lib/swift/host/plugins"; do
  [ -d "$d" ] && PLUGIN_ARGS+=(-plugin-path "$d")
done
MODE="${1:-release}"   # optimized by default (debug builds are 3-10x slower in the audio/render loops)
# the auto-build loop passes "debug"; only a real debugging session (BM_DEBUG=1) gets an unoptimized build
[ "$MODE" = "debug" ] && [ "${BM_DEBUG:-0}" != "1" ] && MODE=release
OUT="${HONGMIX_CLI_OUT:-build/cli}"   # 2.9.1: build elsewhere so a running test copy stays put
OBJ=$OUT/obj
APP=$OUT/HongMix.app
LOG=build/logs/cli-build.log
mkdir -p "$OBJ" build/logs
mkdir -p build/module-cache
: > "$LOG"
rm -f build/logs/errors.txt

NDI_INC="/Library/NDI SDK for Apple/include"
DL_INC="ThirdParty/DeckLinkSDK/include"
SRT_DIR="$BREW/opt/srt"
CFLAGS=(-O2 -arch arm64 -isysroot "$SDK" -mmacosx-version-min=14.0 -ISources/Core -I"$FF/include" -I"$DL_INC" -ffile-prefix-map="$PWD"=.)
[ -f "$SRT_DIR/include/srt/srt.h" ] && CFLAGS+=(-I"$SRT_DIR/include")
[ -d "$NDI_INC" ] && CFLAGS+=(-I"$NDI_INC")

fail() { grep -E "^[^ ].*error:" "$LOG" | sort -u > build/logs/errors.txt; echo "BUILD FAILED — $(wc -l < build/logs/errors.txt | tr -d ' ')개 오류 (build/logs/errors.txt)"; exit 1; }

echo "FFmpeg: $FF"
[ "$FF" = "$PWD/build/ffmpeg-lgpl" ] || echo "  ⚠︎ 개발용 FFmpeg($FF) 사용 중 — 배포용은 scripts/build-ffmpeg-lgpl.sh 로 LGPL 빌드를 쓰세요 (make-dmg.sh는 GPL이면 중단)"
echo "Swift plugins: ${PLUGIN_ARGS[*]:-없음}" | tee -a "$LOG"
echo "== C/C++ 코어 컴파일"
OBJS=()
for f in Sources/Core/*.c; do
  o="$OBJ/$(basename "$f" .c).o"
  clang -std=gnu11 "${CFLAGS[@]}" -c "$f" -o "$o" >>"$LOG" 2>&1 || fail
  OBJS+=("$o")
done
clang++ -std=c++17 "${CFLAGS[@]}" -c Sources/Core/mc_decklink.cpp -o "$OBJ/mc_decklink.o" >>"$LOG" 2>&1 || fail
OBJS+=("$OBJ/mc_decklink.o")
if [ -f "$DL_INC/DeckLinkAPIDispatch.cpp" ]; then
  clang++ -std=c++17 "${CFLAGS[@]}" -w -c "$DL_INC/DeckLinkAPIDispatch.cpp" -o "$OBJ/dl_dispatch.o" >>"$LOG" 2>&1 || fail
  OBJS+=("$OBJ/dl_dispatch.o")
fi

# ---- Embedded browser engine (Chromium Embedded Framework), like vMix's Web Browser input
CEF=ThirdParty/cef
CEF_WRAPPER="$CEF/build/libcef_dll_wrapper/libcef_dll_wrapper.a"
CEF_FW="$CEF/Release/Chromium Embedded Framework.framework"
CEFFLAGS=(-std=c++20 -fno-rtti -fno-exceptions -arch arm64 -isysroot "$SDK" -mmacosx-version-min=14.0 -O2 -ISources/Core -ffile-prefix-map="$PWD"=.)
if [ -f "$CEF_WRAPPER" ] && [ -d "$CEF_FW" ]; then
  echo "== 내장 브라우저 엔진 (CEF $(cat $CEF/CEF_DIST.txt 2>/dev/null | sed -E 's/cef_binary_([^+]+).*/\1/'))"
  clang++ "${CEFFLAGS[@]}" -I"$CEF" -DMC_HAVE_CEF=1 -fobjc-arc -c Sources/Core/mc_web.mm -o "$OBJ/mc_web.o" >>"$LOG" 2>&1 || fail
  # 2.9.6 (experimental, option chromiumOutOfProcess): the app side of "Chromium in its own process"
  clang++ "${CEFFLAGS[@]}" -fobjc-arc -c Sources/Core/mc_web_remote.mm -o "$OBJ/mc_web_remote.o" >>"$LOG" 2>&1 || fail
  OBJS+=("$OBJ/mc_web.o" "$OBJ/mc_web_remote.o" "$CEF_WRAPPER")
  clang++ "${CEFFLAGS[@]}" -I"$CEF" Sources/Core/mc_web_helper.cpp "$CEF_WRAPPER" -o "$OBJ/HongMix Helper" >>"$LOG" 2>&1 || fail
  # …and its host: the same engine (mc_web.o) in a small helper that HongMix starts only with that option on
  clang++ "${CEFFLAGS[@]}" -I"$CEF" -fobjc-arc -c Sources/Core/mc_web_host.mm -o "$OBJ/mc_web_host.o" >>"$LOG" 2>&1 || fail
  clang++ "${CEFFLAGS[@]}" "$OBJ/mc_web_host.o" "$OBJ/mc_web.o" "$OBJ/mc_web_remote.o" "$CEF_WRAPPER" \
    -framework AppKit -framework IOSurface -framework Metal -framework CoreFoundation \
    -o "$OBJ/HongMix Web Host" >>"$LOG" 2>&1 || fail
  HAVE_CEF=1
else
  # 2.9.5: soak / release-like builds must not silently lose Chromium (a no-CEF build also has no CEF allocator,
  # so it is not comparable with a release in A/B soaks). HONGMIX_REQUIRE_CEF=1 stops here instead.
  if [ "${HONGMIX_REQUIRE_CEF:-0}" = 1 ]; then
    echo "중단: HONGMIX_REQUIRE_CEF=1 인데 $CEF_FW 또는 $CEF_WRAPPER 가 없습니다 (ThirdParty/cef 위치 확인: ThirdParty/ThirdParty/cef 처럼 한 단계 깊으면 안 됨)"
    exit 1
  fi
  echo "== 내장 브라우저 엔진 없음 (scripts/fetch-cef.sh 로 받으면 포함됩니다) — 릴리스와 다른 빌드 (A/B 시험에 쓰지 말 것)"
  clang++ "${CEFFLAGS[@]}" -c Sources/Core/mc_web.mm -o "$OBJ/mc_web.o" >>"$LOG" 2>&1 || fail
  OBJS+=("$OBJ/mc_web.o")
  HAVE_CEF=0
fi

# ---- Sony Camera Remote SDK (CCU, Sources/Core/mc_sony.cpp): only when it is on this Mac. Sony's licence forbids
# sharing the SDK, so it never goes in the repo; without it the bridge answers "not available".
CRSDK="${CRSDK:-$HOME/SDKs/CrSDK/RemoteCli}"
SONY_LINK=()
if [ -f "$CRSDK/external/crsdk/libCr_Core.dylib" ] && [ -f "$CRSDK/app/CRSDK/CameraRemote_SDK.h" ]; then
  echo "== Sony Camera Remote SDK ($CRSDK)"
  clang++ -std=c++17 "${CFLAGS[@]}" -I"$CRSDK/app/CRSDK" -DMC_HAVE_CRSDK=1 -c Sources/Core/mc_sony.cpp -o "$OBJ/mc_sony.o" >>"$LOG" 2>&1 || fail
  # rpaths: the app, and the Backstage helper (the same binary inside Contents/Helpers/…app)
  SONY_LINK=(-L"$CRSDK/external/crsdk" -lCr_Core -Xlinker -rpath -Xlinker @executable_path/../Frameworks
             -Xlinker -rpath -Xlinker @executable_path/../../../../Frameworks)
  HAVE_SONY=1
else
  echo "== Sony SDK 없음 (~/SDKs/CrSDK/RemoteCli 에 두면 Sony 카메라 제어가 포함됩니다)"
  clang++ -std=c++17 "${CFLAGS[@]}" -c Sources/Core/mc_sony.cpp -o "$OBJ/mc_sony.o" >>"$LOG" 2>&1 || fail
  HAVE_SONY=0
fi
OBJS+=("$OBJ/mc_sony.o")

echo "== Swift 컴파일 + 링크"
SWIFT_OPT=-Onone
[ "$MODE" = "release" ] && SWIFT_OPT=-O
echo "빌드 모드: $MODE ($SWIFT_OPT)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
SWIFT_FILES=()
while IFS= read -r f; do SWIFT_FILES+=("$f"); done < <(find Sources/App -name "*.swift" | sort)
swiftc -j "$(sysctl -n hw.ncpu)" -parse-as-library -swift-version 5 $SWIFT_OPT -g -file-prefix-map "$PWD"=. -sdk "$SDK" -continue-building-after-errors \
  -module-cache-path "$PWD/build/module-cache" \
  -target arm64-apple-macos14.0 \
  -module-name HongMix \
  -import-objc-header Sources/Core/HongMix-Bridging-Header.h \
  "${PLUGIN_ARGS[@]}" \
  -ISources/Core -Xcc -I"$FF/include" \
  "${SWIFT_FILES[@]}" "${OBJS[@]}" \
  -L"$FF/lib" -lavformat -lavcodec -lavutil -lswscale -lswresample -lc++ \
  -L"$SRT_DIR/lib" -lsrt -Xlinker -rpath -Xlinker "$SRT_DIR/lib" \
  "${SONY_LINK[@]}" \
  -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation \
  -framework AppKit -framework IOSurface \
  -Xlinker -rpath -Xlinker "$FF/lib" \
  -o "$APP/Contents/MacOS/HongMix" >>"$LOG" 2>&1 || fail

echo "== 앱 번들 구성"
sed -e 's/$(EXECUTABLE_NAME)/HongMix/' -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.hongseunghoon.HongMix/' \
    -e 's/$(PRODUCT_NAME)/HongMix/' -e 's/$(MACOSX_DEPLOYMENT_TARGET)/14.0/' \
    Resources/Info.plist > "$APP/Contents/Info.plist"
cp Sources/Shaders/Mixer.metal "$APP/Contents/Resources/"
[ -f Resources/en.json ] && cp Resources/en.json "$APP/Contents/Resources/"
cp docs/api/functions.json "$APP/Contents/Resources/"          # Macro Panel: the function list in the key editor
# English and Korean localizations: macOS uses them for its own menus (Edit, Window, Services…) and the
# open / save panels — without them every Mac showed those in Korean (GitHub #7).
for L in en ko; do
  mkdir -p "$APP/Contents/Resources/$L.lproj"
  printf '"CFBundleName" = "HongMix";\n' > "$APP/Contents/Resources/$L.lproj/InfoPlist.strings"
done
cp Resources/caption-terms-ko.txt Resources/caption-corrections-ko.csv "$APP/Contents/Resources/" 2>/dev/null
cp "Resources/HongMix Focus.shortcut" "$APP/Contents/Resources/" 2>/dev/null
cp "Resources/H Title Exporter.jsx" "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/demo"; cp Resources/demo/*.jpg "$APP/Contents/Resources/demo/"          # stills on the demo cards
python3 -I tests/intercom/check_pages.py "$(mktemp -d)" >/dev/null || { echo "BUILD FAILED: intercom page and its security policy differ (tests/intercom/check_pages.py --csp)"; exit 1; }
cp Resources/intercom-hub.html Resources/intercom-phone.html "$APP/Contents/Resources/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
if [ "$HAVE_CEF" = 1 ]; then
  mkdir -p "$APP/Contents/Frameworks"
  ditto "$CEF_FW" "$APP/Contents/Frameworks/Chromium Embedded Framework.framework"
  cp "$CEF/CREDITS.html" "$APP/Contents/Resources/CREDITS.html" 2>/dev/null
  cp "$CEF/LICENSE.txt" "$APP/Contents/Resources/CEF-LICENSE.txt" 2>/dev/null
  # Chromium looks for these helper bundles next to the framework (one binary, five roles)
  # 2.9.6: Chromium host for the experimental out-of-process mode (Contents/Helpers, own bundle id, no Dock icon)
  WH="$APP/Contents/Helpers/HongMix Web Host.app"
  rm -rf "$WH"; mkdir -p "$WH/Contents/MacOS"
  cp "$OBJ/HongMix Web Host" "$WH/Contents/MacOS/HongMix Web Host"
  cat > "$WH/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>HongMix Web Host</string>
<key>CFBundleIdentifier</key><string>com.hongseunghoon.HongMix.webhost</string>
<key>CFBundleName</key><string>HongMix Web Host</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict></plist>
PLIST
  for SUFFIX in "" " (GPU)" " (Renderer)" " (Plugin)" " (Alerts)"; do
    H="$APP/Contents/Frameworks/HongMix Helper$SUFFIX.app"
    mkdir -p "$H/Contents/MacOS"
    cp "$OBJ/HongMix Helper" "$H/Contents/MacOS/HongMix Helper$SUFFIX"
    ID=$(echo "$SUFFIX" | tr -d ' ()' | tr 'A-Z' 'a-z'); [ -n "$ID" ] && ID=".$ID"
    cat > "$H/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>HongMix Helper$SUFFIX</string>
<key>CFBundleIdentifier</key><string>com.hongseunghoon.HongMix.helper$ID</string>
<key>CFBundleName</key><string>HongMix Helper$SUFFIX</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict></plist>
PLIST
  done
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"
# Crash safety net "Backstage" (UI/Backstage.swift): the same binary in its own helper bundle with its own
# bundle id, so macOS never mistakes it for HongMix (a click on HongMix must still open HongMix).
BS="$APP/Contents/Helpers/HongMix Backstage.app"
rm -rf "$BS"; mkdir -p "$BS/Contents/MacOS" "$BS/Contents/Resources"
cp "$APP/Contents/MacOS/HongMix" "$BS/Contents/MacOS/HongMix Backstage"
[ -f Resources/en.json ] && cp Resources/en.json "$BS/Contents/Resources/"
cat > "$BS/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>HongMix Backstage</string>
<key>CFBundleIdentifier</key><string>com.hongseunghoon.HongMix.backstage</string>
<key>CFBundleName</key><string>HongMix Backstage</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign "$SIGN_ID" "$BS" >>"$LOG" 2>&1
# Updater (Sources/Updater): copied out of the app to swap it for a new version, so it stands alone
UPD="$APP/Contents/Helpers/HongMix Updater.app"
rm -rf "$UPD"; mkdir -p "$UPD/Contents/MacOS"
swiftc -swift-version 5 -O -sdk "$SDK" -target arm64-apple-macos14.0 -module-name HongMixUpdater -module-cache-path "$PWD/build/module-cache" -file-prefix-map "$PWD"=. \
  -o "$UPD/Contents/MacOS/HongMix Updater" Sources/Updater/main.swift Sources/App/Engine/UpdatePlan.swift >>"$LOG" 2>&1 || fail
strip -S -x "$UPD/Contents/MacOS/HongMix Updater"
cat > "$UPD/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>HongMix Updater</string>
<key>CFBundleIdentifier</key><string>com.hongseunghoon.HongMix.updater</string>
<key>CFBundleName</key><string>HongMix Updater</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign "$SIGN_ID" "$UPD" >>"$LOG" 2>&1
if [ -f ThirdParty/omt/libomt.dylib ] && [ -f ThirdParty/omt/libvmx.dylib ]; then
  # OMT (Open Media Transport, MIT): loaded at runtime by mc_omt.c; libomt finds libvmx next to it
  mkdir -p "$APP/Contents/Frameworks"
  cp ThirdParty/omt/libomt.dylib ThirdParty/omt/libvmx.dylib "$APP/Contents/Frameworks/"
  codesign --force --sign "$SIGN_ID" "$APP/Contents/Frameworks/libvmx.dylib" "$APP/Contents/Frameworks/libomt.dylib" >>"$LOG" 2>&1
else
  echo "  (OMT 라이브러리 없음 — scripts/fetch-omt.sh 로 받으면 OMT 입력이 동작합니다)"
fi
if [ "$HAVE_SONY" = 1 ]; then
  # Sony's libraries next to the app's; the SDK loads its network / USB adapters from Frameworks/CrAdapter
  mkdir -p "$APP/Contents/Frameworks/CrAdapter"
  cp "$CRSDK"/external/crsdk/*.dylib "$APP/Contents/Frameworks/"
  cp "$CRSDK"/external/crsdk/CrAdapter/*.dylib "$APP/Contents/Frameworks/CrAdapter/"
  for L in "$APP/Contents/Frameworks/CrAdapter/"*.dylib "$APP/Contents/Frameworks/"lib{Cr_Core,monitor_protocol,monitor_protocol_pf}.dylib; do
    codesign --force --sign "$SIGN_ID" "$L" >>"$LOG" 2>&1
  done
fi
if [ "$HAVE_CEF" = 1 ]; then
  codesign --force --sign "$SIGN_ID" "$APP/Contents/Frameworks/Chromium Embedded Framework.framework" >>"$LOG" 2>&1
  for H in "$APP/Contents/Frameworks/"HongMix\ Helper*.app; do codesign --force --sign "$SIGN_ID" "$H" >>"$LOG" 2>&1; done
  codesign --force --sign "$SIGN_ID" "$APP/Contents/Helpers/HongMix Web Host.app" >>"$LOG" 2>&1
fi
# Phone intercom: the helper for its temporary web address
bash scripts/cloudflared.sh put "$APP" "$SIGN_ID" || { echo "BUILD FAILED — cloudflared"; exit 1; }
codesign --force --sign "$SIGN_ID" "$APP" >>"$LOG" 2>&1 || echo "  (codesign 경고 — 로그 참고)"

echo "BUILD SUCCEEDED → $APP"
echo "실행: open $APP"
