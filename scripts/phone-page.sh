#!/bin/bash
# The fixed phone page for the gh-pages branch (GitHub Pages): phone/<checksum>/index.html, one folder for each version of the page.
# Never change or remove a folder that was published: HongMix versions in use look for exactly that one.
#   bash scripts/phone-page.sh <folder>          write it (uploads nothing)
#   bash scripts/phone-page.sh check [base]      is this version's page online, byte for byte
set -e
cd "$(dirname "$0")/.."
P=Resources/intercom-phone.html; N=$(shasum -a 256 "$P" | cut -c1-16)
if [ "$1" = check ]; then
  T=$(mktemp); trap 'rm -f "$T"' EXIT
  curl -fsS --compressed --max-time 20 -o "$T" "${2:-https://hongmix.github.io/HongMix/phone/}$N/" && cmp "$T" "$P" && echo "PASS: fixed phone page $N"
  exit
fi
[ -n "$1" ] || { echo "folder?"; exit 1; }
mkdir -p "$1/phone/$N"; cp "$P" "$1/phone/$N/index.html"; touch "$1/.nojekyll"
printf 'User-agent: *\nDisallow: /\n' > "$1/robots.txt"
echo "$1/phone/$N/index.html"
