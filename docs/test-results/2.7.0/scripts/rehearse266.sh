#!/bin/bash
# HANDOFF-2.6.6 §4 merge steps on a fresh clone at 43c30f5; compares the result with the tested tree.
set -e
S=/private/tmp/claude-501/s/385591498750/scratchpad; R=$S/reh266; rm -rf $R
git clone -q https://github.com/HongMix/HongMix.git $R && cd $R
git checkout -q main; test "$(git rev-parse --short HEAD)" = 43c30f5 || { echo "main moved: $(git rev-parse --short HEAD)"; exit 1; }
M="$HOME/Desktop/HongMix/HongMix 2.6.6 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
(cd "$M/.." && shasum -a 256 -c SHA256.txt)
for n in 86 87 88 89 90 91; do git fetch -q origin pull/$n/head:pr$n; done
echo "heads: $(for n in 86 87 88 89 90 91; do git rev-parse --short pr$n; done | tr "\n" " ")"
for n in 86 87 88 89; do git merge --no-ff -q pr$n -m "Merge PR #$n by @otiumvisuals"; done
git merge --no-ff -q pr90 -m "Merge PR #90 by @otiumvisuals" || {
  test "$(git diff --name-only --diff-filter=U | tr '\n' ' ')" = "Resources/en.json Sources/App/UI/SwitcherPanels.swift " || { echo "unexpected conflicts #90"; exit 1; }
  cp "$M/resolved/pr90-en.json" Resources/en.json; cp "$M/resolved/pr90-SwitcherPanels.swift" Sources/App/UI/SwitcherPanels.swift
  git add Resources/en.json Sources/App/UI/SwitcherPanels.swift; git commit -q --no-edit; }
git merge --no-ff -q pr91 -m "Merge PR #91 by @otiumvisuals" || {
  test "$(git diff --name-only --diff-filter=U | tr '\n' ' ')" = "Resources/en.json " || { echo "unexpected conflicts #91"; exit 1; }
  cp "$M/resolved/pr91-en.json" Resources/en.json; git add Resources/en.json; git commit -q --no-edit; }
git apply "$M/2.6.6.patch"; git add Sources Resources tests docs scripts
git commit -q -m "HongMix 2.6.6: PR follow-ups, build 223"
for d in Sources Resources tests scripts docs companion-module .github; do diff -rq $d $S/v266/$d >/dev/null && echo "same $d" || { echo "DIFF $d"; diff -rq $d $S/v266/$d | head -5; }; done
for f in AGENTS.md ARCHITECTURE.md CLAUDE.md; do cmp -s $f $S/v266/$f && echo "same $f" || echo "DIFF $f"; done
git status --short | head
