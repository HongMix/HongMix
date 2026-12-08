#!/bin/zsh
# #109 live check: option on + password; Basic from a page (ambient creds) refused, X-HongMix-Key accepted, LAN/no-origin rules as before
U="http://127.0.0.1:8088/api/?Function="; O="Origin: https://example.app"; PW="$1"
c() { curl -s -o /dev/null -w "%{http_code}" -m3 "$@"; }
echo "no-origin, no pw (Companion/curl):        $(c "${U}")"
echo "no-origin, Basic pw:                       $(c -u ":$PW" "${U}")"
echo "page, Basic pw (ambient) -> 401 expected:  $(c -H "$O" -u ":$PW" "${U}")"
echo "page, X-HongMix-Key wrong -> 401:          $(c -H "$O" -H "X-HongMix-Key: nope" "${U}")"
echo "page, X-HongMix-Key ok -> 200:             $(c -H "$O" -H "X-HongMix-Key: $PW" "${U}")"
echo "page, ACAO header:                         $(curl -s -D - -o /dev/null -m3 -H "$O" -H "X-HongMix-Key: $PW" "${U}" | grep -i access-control-allow-origin | tr -d '\r')"
echo "preflight:                                 $(curl -s -D - -o /dev/null -m3 -X OPTIONS -H "$O" "${U}" | grep -iE '^HTTP|allow-headers|private-network' | tr -d '\r' | tr '\n' ' ')"
echo "page, evil Host -> refused:                $(c -H "$O" -H "Host: evil.com:8088" -H "X-HongMix-Key: $PW" "${U}")"
for i in 1 2 3 4 5; do c -H "$O" -H "X-HongMix-Key: bad$i" "${U}" >/dev/null; done
echo "after 5 wrong -> 429:                      $(c -H "$O" -H "X-HongMix-Key: $PW" "${U}")"
echo "Companion unaffected during block:         $(c -u ":$PW" "${U}")"
