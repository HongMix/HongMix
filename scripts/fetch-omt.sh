#!/bin/bash
# Fetches the official OMT (Open Media Transport, MIT) libraries for macOS into ThirdParty/omt/:
# libomt.dylib + libvmx.dylib (universal arm64 + x86_64). build-cli.sh bundles them in Contents/Frameworks;
# without them HongMix still builds and runs, and the OMT input says the library is missing.
set -euo pipefail
cd "$(dirname "$0")/.."
VER=v1.0.0.19
ZIP=OpenMediaTransport.Binaries.Release.$VER.zip
SHA=c62460174499dabe703e3e57372daf5f1dd95f890355d11e30052b9ed35bdac4
DEST=ThirdParty/omt
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
curl -fL --retry 3 -o "$TMP/$ZIP" "https://github.com/openmediatransport/libomtnet/releases/download/$VER/$ZIP"
echo "$SHA  $TMP/$ZIP" | shasum -a 256 -c -
unzip -q "$TMP/$ZIP" 'Libraries/MacOS/*' -d "$TMP/x"
mkdir -p "$DEST"
cp "$TMP/x/Libraries/MacOS/libomt.dylib" "$TMP/x/Libraries/MacOS/libvmx.dylib" "$DEST/"
echo "OMT $VER → $DEST"
