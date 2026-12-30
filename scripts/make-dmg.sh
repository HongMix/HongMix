#!/bin/bash
# Mac에서 실행: Release 빌드 → FFmpeg 라이브러리 앱 내부 포함 → 서명(ad-hoc) → HongMix.dmg 생성
# 사용법: ./scripts/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v brew >/dev/null 2>&1; then
  for p in "$HOME/.homebrew/bin/brew" /opt/homebrew/bin/brew /usr/local/bin/brew; do
    [ -x "$p" ] && eval "$("$p" shellenv)" && break
  done
fi
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"

APP_NAME="HongMix"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist 2>/dev/null || echo 1.0)"
BUILD_DIR="build"
APP="$BUILD_DIR/Build/Products/Release/$APP_NAME.app"
DMG="$BUILD_DIR/${APP_NAME}-${VERSION}.dmg"
# 서명: 기본은 ad-hoc (공개 배포용). 이 맥 개발용으로 권한을 빌드 간 유지하려면 키체인의 고정 인증서를
# "코드 서명에 신뢰"로 지정한 뒤:  SIGN_ID="HongMix Code Signing" ./scripts/make-dmg.sh
# (그 인증서를 신뢰하지 않는 다른 맥에서는 화면 녹화 권한이 적용되지 않으므로 공개 배포에는 쓰지 말 것)
# Developer ID가 있으면: SIGN_ID="Developer ID Application: ..." ./scripts/make-dmg.sh
SIGN_ID="${SIGN_ID:--}"

command -v brew >/dev/null || { echo "Homebrew가 필요합니다: https://brew.sh"; exit 1; }
# LGPL FFmpeg (GPL 부품 없음) — 없으면 먼저 빌드
[ -d build/ffmpeg-lgpl/include/libavformat ] || bash scripts/build-ffmpeg-lgpl.sh
command -v dylibbundler >/dev/null || brew install dylibbundler

if [ "${USE_XCODE:-0}" = 1 ] && xcodebuild -version >/dev/null 2>&1; then   # 기본은 CLT 빌드(LGPL FFmpeg 사용)
  command -v xcodegen >/dev/null || brew install xcodegen
  echo "==> Xcode 프로젝트 생성"
  xcodegen generate
  echo "==> Release 빌드 (Xcode)"
  xcodebuild -project "$APP_NAME.xcodeproj" -scheme "$APP_NAME" -configuration Release \
    -derivedDataPath "$BUILD_DIR" HOMEBREW_PREFIX="$HOMEBREW_PREFIX" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- build | \
    grep -E "error:|BUILD (SUCCEEDED|FAILED)" || true
else
  echo "==> Release 빌드 (Command Line Tools)"
  bash scripts/build-cli.sh release
  APP="$BUILD_DIR/cli/$APP_NAME.app"
fi
[ -d "$APP" ] || { echo "빌드 실패: $APP 없음"; exit 1; }

echo "==> FFmpeg 등 Homebrew 라이브러리를 앱 안에 포함 (다른 Mac에서도 실행되도록)"
mkdir -p "$APP/Contents/Frameworks"
# -s: FFmpeg built in a temporary folder keeps that folder in its library paths; look in build/ffmpeg-lgpl/lib.
# </dev/null: never wait for typed input (dylibbundler asks again forever when a library can't be found).
dylibbundler -of -b -cd -s "$PWD/build/ffmpeg-lgpl/lib" \
  -x "$APP/Contents/MacOS/$APP_NAME" \
  -d "$APP/Contents/Frameworks/" \
  -p "@executable_path/../Frameworks/" >/dev/null </dev/null
# dylibbundler can add the same LC_RPATH more than once → dyld refuses to launch. Keep exactly one.
BIN="$APP/Contents/MacOS/$APP_NAME"
RP="@executable_path/../Frameworks/"
while [ "$(otool -l "$BIN" | grep -c "path $RP ")" -gt 0 ]; do
  install_name_tool -delete_rpath "$RP" "$BIN" 2>/dev/null || break
done
install_name_tool -add_rpath "$RP" "$BIN"
# build-machine paths (e.g. /Users/…/build/ffmpeg-lgpl/lib) must not ship in the binary
for r in $(otool -l "$BIN" | awk '/LC_RPATH/{getline; getline; print $2}' | grep -v '^@'); do
  install_name_tool -delete_rpath "$r" "$BIN" 2>/dev/null || true
done
echo "  rpath: $(otool -l "$BIN" | grep -c "path $RP ")개"
# Backstage helper: same binary, four folders deeper → its library paths point up to HongMix's Frameworks
BSX="$APP/Contents/Helpers/HongMix Backstage.app/Contents/MacOS/HongMix Backstage"
if [ -f "$BSX" ]; then
  cp "$BIN" "$BSX"
  for lib in $(otool -L "$BSX" | awk '/@executable_path\/\.\.\/Frameworks\//{print $1}'); do
    install_name_tool -change "$lib" "${lib/@executable_path\/..\/Frameworks\//@executable_path/../../../../Frameworks/}" "$BSX"
  done
  install_name_tool -delete_rpath "$RP" "$BSX" 2>/dev/null; install_name_tool -add_rpath "@executable_path/../../../../Frameworks/" "$BSX"
fi
# Libraries load each other relative to themselves (@loader_path), not to the program that started them:
# the Backstage helper sits four folders deeper, and "@executable_path/../Frameworks" from there does not exist.
for d in "$APP/Contents/Frameworks/"*.dylib; do
  [ -L "$d" ] && continue
  for dep in $(otool -L "$d" | awk 'NR>1 && /@executable_path\/\.\.\/Frameworks\//{print $1}'); do
    install_name_tool -change "$dep" "@loader_path/${dep#@executable_path/../Frameworks/}" "$d" 2>/dev/null
  done
done
# 기능 안전장치: DeckLink 헤더 없이 빌드하면 경고만 나고 DeckLink가 빠진 앱이 만들어짐 (3.0.1~3.0.4가 그랬음) → 배포 중단
if ! nm "$APP/Contents/MacOS/HongMix" 2>/dev/null | grep -c 'CreateDeckLinkIteratorInstance' >/dev/null; then
  echo "배포 중단: 이 앱에는 DeckLink 기능이 없습니다. ThirdParty/DeckLinkSDK/include 에 Blackmagic DeckLink SDK 헤더를 넣고 다시 빌드하세요."; exit 1
fi
echo "  DeckLink 기능 확인"
# 라이선스 안전장치: 배포 앱에 GPL/nonfree FFmpeg나 GPL 코덱이 들어가면 중단
if strings "$APP/Contents/Frameworks/"libavcodec*.dylib 2>/dev/null | grep -E -- "--enable-(gpl|nonfree)" >/dev/null; then
  echo "배포 중단: GPL/nonfree로 빌드된 FFmpeg입니다. scripts/build-ffmpeg-lgpl.sh 로 LGPL FFmpeg를 먼저 빌드하세요."; exit 1
fi
if ls "$APP/Contents/Frameworks/" | grep -iE "x264|x265|xvid|fdk" >/dev/null; then
  echo "배포 중단: GPL/nonfree 코덱 라이브러리가 포함되어 있습니다."; exit 1
fi
if strings "$APP/Contents/Frameworks/"libav*.dylib "$APP/Contents/Frameworks/"libsw*.dylib 2>/dev/null | grep '/Users/' >/dev/null; then
  echo "배포 중단: FFmpeg 라이브러리에 빌드 Mac의 사용자 경로가 남아 있습니다."; exit 1
fi
echo "  FFmpeg 라이선스 확인: LGPL (GPL/nonfree 부품 없음)"

NDI_LIB="${HONGMIX_NDI_LIB:-/Library/NDI SDK for Apple/lib/macOS/libndi.dylib}"
NDI_MIN="6.4.0"
# 배포 안전장치: 빌드 Mac의 NDI SDK가 그대로 DMG에 들어가므로 오래된 버전이면 중단
if [ ! -f "$NDI_LIB" ]; then
  echo "  경고: NDI SDK 없음 ($NDI_LIB) — 이 DMG에는 NDI가 포함되지 않습니다. 공개 배포 전 NDI SDK for Apple $NDI_MIN 이상을 설치하세요 (https://ndi.video)."
else
  NDI_VER="$(strings "$NDI_LIB" | awk '/^NDI SDK APPLE .* [0-9]+\.[0-9]+\.[0-9]+/{print $NF; exit}' || true)"
  if [ -z "$NDI_VER" ] || [ "$(printf '%s\n%s\n' "$NDI_MIN" "$NDI_VER" | sort -t. -k1,1n -k2,2n -k3,3n | head -1)" != "$NDI_MIN" ]; then
    echo "배포 중단: NDI SDK ${NDI_VER:-버전 알 수 없음} 발견, $NDI_MIN 이상이 필요합니다. https://ndi.video 에서 NDI SDK for Apple을 업데이트하세요."; exit 1
  fi
  echo "  NDI SDK $NDI_VER"
fi
if [ -f "$NDI_LIB" ]; then
  echo "==> NDI 런타임 포함 (NDI® is a registered trademark of Vizrt NDI AB)"
  cp "$NDI_LIB" "$APP/Contents/Frameworks/libndi.dylib"
  [ -f "/Library/NDI SDK for Apple/licenses/libndi_licenses.txt" ] && cp "/Library/NDI SDK for Apple/licenses/libndi_licenses.txt" "$APP/Contents/Resources/"
fi

echo "==> 코드 서명 ($SIGN_ID)"
find "$APP/Contents/Frameworks" -name "*.dylib" -exec codesign --force --sign "$SIGN_ID" {} \;
codesign --force --deep --sign "$SIGN_ID" "$APP"
# --deep signs the intercom helper without its hardened runtime: once more, then the app around it
bash scripts/cloudflared.sh sign "$APP" "$SIGN_ID"; codesign --force --sign "$SIGN_ID" "$APP"
codesign --verify --deep --strict "$APP" && echo "  서명 확인 OK"

PRODUCT="HongMix"
echo "==> 배포용 앱: $PRODUCT.app (실행 파일 이름도 $PRODUCT)"
STAGE="$(mktemp -d)"
# Allow choosing a delivery folder and preserve files from earlier builds.
DIST="${HONGMIX_DIST_DIR:-$BUILD_DIR/dist}"; mkdir -p "$DIST"
cp -R "$APP" "$STAGE/$PRODUCT.app"
SA="$STAGE/$PRODUCT.app"
[ "$APP_NAME" = "$PRODUCT" ] || mv "$SA/Contents/MacOS/$APP_NAME" "$SA/Contents/MacOS/$PRODUCT"
# 배포본에는 디버그 정보(dSYM, 심볼) 없이 — 개발 경로·소스 파일 이름이 들어가지 않도록
rm -rf "$SA/Contents/MacOS/"*.dSYM
strip -S -x "$SA/Contents/MacOS/$PRODUCT" 2>/dev/null || true
# Backstage helper (same program): strip it too
BSH="$SA/Contents/Helpers/HongMix Backstage.app/Contents/MacOS/HongMix Backstage"
[ -f "$BSH" ] && { strip -S -x "$BSH" 2>/dev/null || true; }
# 2.9.6: Chromium host (experimental out-of-process mode): strip it too
WHH="$SA/Contents/Helpers/HongMix Web Host.app/Contents/MacOS/HongMix Web Host"
[ -f "$WHH" ] && { strip -S -x "$WHH" 2>/dev/null || true; }
# 오픈소스 고지 (FFmpeg, SRT, NDI, Chromium …)
[ -f docs/THIRD-PARTY-NOTICES.txt ] && cp docs/THIRD-PARTY-NOTICES.txt "$SA/Contents/Resources/"
mkdir -p "$SA/Contents/Resources/licenses"
cp build/ffmpeg-lgpl/COPYING.LGPLv3 build/ffmpeg-lgpl/COPYING.GPLv3 "$SA/Contents/Resources/licenses/" 2>/dev/null || true
[ -f LICENSE ] && cp LICENSE "$SA/Contents/Resources/licenses/HongMix-LICENSE.txt"
cp docs/licenses/*.txt "$SA/Contents/Resources/licenses/"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $PRODUCT" "$SA/Contents/Info.plist"
codesign --force --deep --sign "$SIGN_ID" "$SA"
bash scripts/cloudflared.sh sign "$SA" "$SIGN_ID"; codesign --force --sign "$SIGN_ID" "$SA"
codesign --verify --deep --strict "$SA" && echo "  배포 앱 서명 확인 OK"
bash scripts/cloudflared.sh check "$SA" || { echo "배포 중단: 폰 인터컴의 주소 도우미(cloudflared)가 없거나 올바르지 않습니다."; exit 1; }

# 설명서 (한국어 / English)
[ -f docs/HongMix-설명서.txt ] && cp docs/HongMix-설명서.txt "$STAGE/HongMix 설명서 (한국어).txt"
[ -f docs/HongMix-Manual-EN.txt ] && cp docs/HongMix-Manual-EN.txt "$STAGE/HongMix Manual (English).txt"

echo "==> DMG 생성"
DMG="$DIST/${PRODUCT}-${VERSION}.dmg"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$PRODUCT $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

echo "==> PKG 설치 파일 생성 (더블클릭 → /Applications 에 설치)"
# macOS 보안(격리 표시)은 건드리지 않습니다. 경고 없이 열리게 하려면 Developer ID 서명 + 공증(notarytool)이 필요:
#   SIGN_ID="Developer ID Application: …" ./scripts/make-dmg.sh  →  xcrun notarytool submit … --wait  →  xcrun stapler staple
ROOT="$(mktemp -d)"; mkdir -p "$ROOT/Applications"
cp -R "$SA" "$ROOT/Applications/"
COMP="$(mktemp -d)/comp.plist"
pkgbuild --analyze --root "$ROOT" "$COMP" >/dev/null
/usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "$COMP" 2>/dev/null || true
# The app belongs to whoever installs it (like dragging it from the DMG), or "Update Now" could not replace it later
PKGS="$(mktemp -d)"
cat > "$PKGS/postinstall" <<'POST'
#!/bin/sh
A="${2%/}/Applications/HongMix.app"
U="$(/usr/bin/stat -f %Su /dev/console)"
case "$U" in ""|root|loginwindow|_*) exit 0 ;; esac
# only for an administrator: anyone else must not end up owning an app that others on this Mac use
/usr/sbin/dseditgroup -o checkmember -m "$U" admin >/dev/null 2>&1 || exit 0
[ -d "$A" ] && [ ! -L "$A" ] && /usr/sbin/chown -R -h "$U:admin" "$A"
exit 0
POST
chmod 755 "$PKGS/postinstall"
pkgbuild --root "$ROOT" --scripts "$PKGS" --component-plist "$COMP" --install-location / \
  --identifier com.hongseunghoon.HongMix.pkg --version "$VERSION" "$DIST/${PRODUCT}-${VERSION}.pkg" >/dev/null
rm -rf "$ROOT" "$PKGS"

echo "==> 자동 업데이트 서명 (HongMix-update.json)"
# "지금 업데이트"는 이 서명이 있는 DMG만 설치합니다. 키는 이 맥에만 있고 저장소에 넣지 않습니다.
# DMG를 다시 만들거나 고치면 이 파일도 다시 만들어야 합니다. 릴리스에는 DMG와 함께 올립니다.
UPDATE_KEY="${HONGMIX_UPDATE_KEY:-$(cd .. && pwd)/HongMIX-signing/update-ed25519.key}"
if [ -f "$UPDATE_KEY" ]; then
  US="$(mktemp -d)"
  swiftc -O -module-cache-path "$US/mc" -o "$US/update-sign" scripts/update-sign/main.swift Sources/App/Engine/UpdatePackage.swift Sources/App/Engine/UpdateCheck.swift
  PB() { /usr/libexec/PlistBuddy -c "Print $1" "$SA/Contents/Info.plist"; }
  "$US/update-sign" sign "$UPDATE_KEY" "$DMG" "$VERSION" "$(PB CFBundleVersion)" "$(PB CFBundleIdentifier)" "$(PB LSMinimumSystemVersion)" "$DIST/HongMix-update.json"
  "$US/update-sign" verify "$DMG" "$DIST/HongMix-update.json" "$VERSION" "$(PB CFBundleIdentifier)"
  rm -rf "$US"
else
  rm -f "$DIST/HongMix-update.json"
  echo "  경고: 서명 키 없음 ($UPDATE_KEY) — 이 버전은 자동으로 설치되지 않고 다운로드 페이지만 열립니다."
fi

# 설명서도 dist 폴더에 같이
[ -f docs/HongMix-설명서.txt ] && cp docs/HongMix-설명서.txt "$DIST/"
[ -f docs/HongMix-Manual-EN.txt ] && cp docs/HongMix-Manual-EN.txt "$DIST/"
[ -f docs/THIRD-PARTY-NOTICES.txt ] && cp docs/THIRD-PARTY-NOTICES.txt "$DIST/"
rm -rf "$STAGE"
cp "$DMG" "$BUILD_DIR/${APP_NAME}-${VERSION}.dmg" 2>/dev/null || true   # (기존 경로 호환)
echo ""
echo "완료: $DIST/${PRODUCT}-${VERSION}.dmg / .pkg"
echo "설치: PKG 더블클릭(권장) 또는 DMG를 열고 HongMix를 Applications로 드래그"
