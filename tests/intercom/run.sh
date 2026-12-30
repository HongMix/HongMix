#!/bin/bash
# Phone intercom: rules, messages, ATEM and TSL bytes (no sound, no network), and the syntax of both pages.
#   bash tests/intercom/run.sh [outdir] [net]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-intercom-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/intercom_test" \
  Sources/App/Engine/IntercomLogic.swift Sources/App/Engine/IntercomTallyLogic.swift Sources/App/Engine/IntercomH264.swift tests/intercom/main.swift
"$OUT/intercom_test"
# one helper and address for the whole run of the app: ended only on quitting and by the "again" button
I=Sources/App/Engine/Intercom.swift
[ "$(grep -rhoE 'tunnel\.stop\(\)' Sources/App | wc -l | tr -d ' ')" = 2 ] && grep -q 'func newAddress() { tunnel.stop(); makeAddress() }' $I && grep -q 'func shutdown() { stop(); tunnel.stop();' $I \
  && echo "PASS: the address stays for links, settings and a stopped intercom" || { echo "FAIL: something else ends the address helper"; exit 1; }
# TestIntercom: direct calls from this Mac only, when started for tests
F=Sources/App/Engine/APIFunctions.swift
[ "$(grep -c 'IntercomEngine.shared.test(' $F)" = 1 ] && grep -q '"testintercom", IntercomEngine.testing {' $F && ! grep -q 'case "testintercom"' $F \
  && grep -q 'private(set) static var program: URL? = Bundle.main.bundleURL' Sources/App/Engine/IntercomTunnel.swift \
  && echo "PASS: TestIntercom is for direct calls only" || { echo "FAIL: TestIntercom"; exit 1; }
python3 -I tests/intercom/check_pages.py "$OUT"
# the router part, against pretend routers on this Mac
mkdir -p "$OUT/doors" && cp tests/intercom/doors.swift "$OUT/doors/main.swift"
swiftc -module-cache-path "$OUT/mcache" -o "$OUT/doors_test" Sources/App/Engine/IntercomDoors.swift "$OUT/doors/main.swift"
"$OUT/doors_test"
# with "net": the parts that listen, on 127.0.0.1 (2 min)
[ "$2" != net ] && exit 0
mkdir -p "$OUT/net" && cp tests/intercom/net.swift "$OUT/net/main.swift"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/net_test" Sources/App/Engine/IntercomLogic.swift Sources/App/Engine/IntercomTallyLogic.swift \
  Sources/App/Engine/IntercomTallyLinks.swift Sources/App/Engine/IntercomTunnel.swift "$OUT/net/main.swift"
"$OUT/net_test"
