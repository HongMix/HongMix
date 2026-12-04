#!/bin/bash
# 2.6.2 merge order with the mechanical resolvers; saves each resolved file to $2/prNN/. usage: pm262.sh <repo> <mergedir>
cd "$1"; M="$2"; R="$(dirname "$0")"
ORDER="44 54 48 50 49 56 47 51 46 52 53 60 67 64 59 65 66 61 62 63 69 71 73 72 70 68"
for n in $ORDER; do
  if git log --format=%s | grep -qx "Merge PR #$n"; then continue; fi
  if git merge -q --no-ff pr$n -m "Merge PR #$n" >/dev/null 2>&1; then echo "#$n ok"; continue; fi
  files=$(git diff --name-only --diff-filter=U)
  echo "#$n conflict: $(echo $files)"
  python3 -I "$R/resolve262.py" $n || { echo "no resolver for #$n"; exit 3; }
  mkdir -p "$M/pr$n"; for f in $files; do cp "$f" "$M/pr$n/"; done
  git add -A; git commit -qm "Merge PR #$n" || exit 4
done
echo done
