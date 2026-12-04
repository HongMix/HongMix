#!/bin/bash
# Rehearsal of the GPT publish steps for 2.6.2 (docs/HANDOFF-2.6.2.md §4) in a clone of GitHub main;
# the result must equal the tested tree.  usage: bash rehearse262.sh <merge folder> <tested tree> [<existing clone>]
set -e
M=$1; T=$2; R=${3:-$(mktemp -d)/reh262}
[ -d "$R/.git" ] || git clone -q https://github.com/HongMix/HongMix "$R"
cd "$R"
git config user.name "Seunghoon Hong"; git config user.email "176268839+HongMix@users.noreply.github.com"
git checkout -q main; git reset -q --hard 794a340   # (rehearsal only: a throw-away clone)
ORDER="44 54 48 50 49 56 47 51 46 52 53 60 67 64 59 65 66 61 62 63 69 71 73 72 70 68"
HEADS="44:17f2254 54:a991b6e 48:c2e05f8 50:28133cc 49:42ccc87 56:5e006e2 47:e96b9bd 51:f693aa3 46:8d3f072
  52:b897778 53:7084907 60:ffbd2ca 67:a5fbcf3 64:6b6c14a 59:7011d86 65:2dd0b5b 66:0c9af8b 61:9c1a19b
  62:d832cb1 63:b7cfc45 69:049ef0a 71:4c6fde4 73:77c1dc4 72:3f6d8eb 70:4d1d821 68:eea6922"
head_of() { for h in $HEADS; do [ "${h%%:*}" = "$1" ] && echo "${h##*:}"; done; }
for n in $ORDER; do
  git fetch -q -f origin pull/$n/head:pr$n
  [ "$(git rev-parse --short=7 pr$n)" = "$(head_of $n)" ] || { echo "PR #$n head moved: $(git rev-parse --short pr$n)"; exit 1; }
done
# where a merge conflicts, the resolved files from $M/prNN replace the conflicted ones
dest() { case "$1" in OutputsSheet.swift|InputEditorSheet.swift|VideoCueWindow.swift) echo Sources/App/UI ;;
  build-cli.sh) echo scripts ;; en.json) echo Resources ;; *) echo Sources/App/Engine ;; esac; }
for n in $ORDER; do
  if [ -d "$M/pr$n" ]; then
    git merge -q --no-ff --no-commit pr$n >/dev/null 2>&1 || true
    for f in "$M/pr$n"/*; do b=$(basename "$f"); cp "$f" "$(dest $b)/$b"; git add "$(dest $b)/$b"; done
    git diff --name-only --diff-filter=U | grep -q . && { echo "#$n: conflict left"; exit 1; }
    git commit -qm "Merge PR #$n by @otiumvisuals"
  else
    git merge -q --no-ff pr$n -m "Merge PR #$n by @otiumvisuals" || { echo "#$n: unexpected conflict"; exit 1; }
  fi
done
git apply "$M/2.6.2.patch"
git add -A Sources Resources docs scripts tests companion-module
git commit -qm "HongMix 2.6.2: PR follow-ups (options off by default, safety fixes, launch crash fix), build 216"
echo "rehearsal HEAD $(git rev-parse --short HEAD)"
ok=1
for d in Sources Resources tests scripts docs companion-module .gitignore project.yml .github; do
  if diff -r -q -x .DS_Store "$R/$d" "$T/$d" >/dev/null 2>&1; then echo "same: $d"; else ok=0; echo "DIFFERENT: $d"; diff -r -q "$R/$d" "$T/$d" | head; fi
done
[ $ok = 1 ] && echo "REHEARSAL OK: identical to the tested tree" || exit 1
