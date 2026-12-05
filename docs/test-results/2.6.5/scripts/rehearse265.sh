#!/bin/bash
# HANDOFF-2.6.5 §4 merge steps on a fresh clone at 069151c; compares the result with the tested tree.
set -e
S=/private/tmp/claude-501/s/385591498750/scratchpad; R=$S/reh265; rm -rf $R
git clone -q https://github.com/HongMix/HongMix.git $R && cd $R
git checkout -q main; test "$(git rev-parse --short HEAD)" = 069151c || { echo "main moved: $(git rev-parse --short HEAD)"; exit 1; }
M="$HOME/Desktop/HongMix/HongMix 2.6.5 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
(cd "$M/.." && shasum -a 256 -c SHA256.txt)
for n in 84 85 42 28 27; do git fetch -q origin pull/$n/head:pr$n; done
echo "heads: $(for n in 84 85 42 28 27; do git rev-parse --short pr$n; done | tr "\n" " ")"
for n in 84 85 42; do git merge --no-ff -q pr$n -m "Merge PR #$n by @otiumvisuals"; done
git merge --no-ff -q pr28 -m "Merge PR #28 (with #27) by @otiumvisuals" || {
  test "$(git diff --name-only --diff-filter=U | tr '\n' ' ')" = "Resources/en.json Sources/App/Engine/CaptureInputs.swift " || { echo "unexpected conflicts"; exit 1; }
  cp "$M/resolved/en.json" Resources/en.json; cp "$M/resolved/CaptureInputs.swift" Sources/App/Engine/CaptureInputs.swift
  git add Resources/en.json Sources/App/Engine/CaptureInputs.swift; git commit -q --no-edit; }
git merge --no-ff -q pr27 -m "Merge PR #27 by @otiumvisuals"
git apply "$M/2.6.5.patch"; git add Sources Resources tests docs scripts .github AGENTS.md ARCHITECTURE.md CLAUDE.md
git commit -q -m "HongMix 2.6.5: PR follow-ups, build 222"
for d in Sources Resources tests scripts docs companion-module .github; do diff -rq $d $S/v265/$d >/dev/null && echo "same $d" || { echo "DIFF $d"; diff -rq $d $S/v265/$d | head -5; }; done
for f in AGENTS.md ARCHITECTURE.md CLAUDE.md; do cmp -s $f $S/v265/$f && echo "same $f" || echo "DIFF $f"; done
git status --short | head
