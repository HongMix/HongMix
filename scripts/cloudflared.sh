#!/bin/bash
# The helper that gives the phone intercom its temporary web address: cloudflared (Apache-2.0), one fixed version, unchanged
# apart from its signature.
#   bash scripts/cloudflared.sh get                  download into ThirdParty/cloudflared/ (never committed)
#   bash scripts/cloudflared.sh put  <app> <id>      copy it into Contents/Helpers (build-cli.sh)
#   bash scripts/cloudflared.sh sign <app> <id>      sign it with the hardened runtime; the app must be signed after it
#   bash scripts/cloudflared.sh check <app>          a release needs it: there, signed, the right version, with its licence
set -euo pipefail
cd "$(dirname "$0")/.."
VER=2026.12.2
TGZ_SHA=9a01239dc2fbdb1af4b7ea7230db612069ae2e6a2ca4466ee70e18b04b7156e3
SHA=fc141a98e7ea45a691b9c5b72fde614b1e5f17bf4ae3e499084a8da6d6595082      # the program inside, as in Cloudflare's release notes
SRC=ThirdParty/cloudflared/cloudflared
APP="${2:-}"; H="$APP/Contents/Helpers/cloudflared"
no() { echo "cloudflared: $*" >&2; exit 1; }
pinned() { [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$SHA" ]; }
# read, not run: macOS may hold a new copy back for a long time before it starts
version() { [ "$(grep -ac "main\.Version=$VER" "$1")" -gt 0 ]; }
case "${1:-}" in
get)
  T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
  curl -fL --retry 3 -o "$T/c.tgz" "https://github.com/cloudflare/cloudflared/releases/download/$VER/cloudflared-darwin-arm64.tgz"
  echo "$TGZ_SHA  $T/c.tgz" | shasum -a 256 -c - >/dev/null || no "the download is not the expected file"
  mkdir "$T/x"; tar xzf "$T/c.tgz" -C "$T/x" cloudflared
  pinned "$T/x/cloudflared" || no "the program is not the expected one"
  mkdir -p "$(dirname "$SRC")"; cp "$T/x/cloudflared" "$SRC"; chmod 755 "$SRC"; echo "cloudflared $VER → $SRC" ;;
put)
  [ -d "$APP/Contents" ] || no "no app at '$APP'"
  rm -f "$H"
  [ -f "$SRC" ] || { echo "  (cloudflared 없음 — scripts/cloudflared.sh get 으로 받으면 폰 인터컴 주소가 동작합니다)"; exit 0; }
  pinned "$SRC" || no "$SRC is not version $VER as published (SHA-256 differs)"
  mkdir -p "$(dirname "$H")"; cp "$SRC" "$H"; chmod 755 "$H"
  version "$H" || no "it does not say $VER"
  bash "$0" sign "$APP" "${3:--}" ;;
sign)
  [ -f "$H" ] || exit 0
  codesign --force --options runtime --identifier cloudflared --sign "${3:--}" "$H" 2>/dev/null || no "signing failed" ;;
check)
  [ -x "$H" ] || no "missing in the app. bash scripts/cloudflared.sh get, then build again"
  codesign --verify --strict "$H" 2>/dev/null || no "not signed, or changed after signing"
  # not grep -q: it stops reading at the first hit, codesign then fails on the closed pipe, and pipefail calls that "no"
  codesign -dv "$H" 2>&1 | grep 'flags=.*runtime' >/dev/null || no "signed without the hardened runtime"
  lipo -archs "$H" | grep -w arm64 >/dev/null || no "not for Apple Silicon"
  version "$H" || no "not version $VER"
  [ -s "$APP/Contents/Resources/licenses/cloudflared-LICENSE.txt" ] || no "its licence text is missing in the app"
  grep -q cloudflared "$APP/Contents/Resources/THIRD-PARTY-NOTICES.txt" 2>/dev/null || no "the notices do not name it"
  echo "  cloudflared $VER 확인 (서명, hardened runtime, 라이선스)" ;;
*) sed -n '2,8p' "$0"; exit 2 ;;
esac
