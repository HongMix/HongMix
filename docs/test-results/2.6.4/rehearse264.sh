#!/bin/bash
# HANDOFF-2.6.4 §4 merge steps on a fresh clone at 18469ac; compares the result with the tested tree.
set -e
S=/private/tmp/claude-501/s/385591498750/scratchpad; R=$S/reh264; rm -rf $R
git clone -q https://github.com/HongMix/HongMix.git $R && cd $R
git checkout -q main; test "$(git rev-parse --short HEAD)" = 18469ac || { echo "main moved: $(git rev-parse --short HEAD)"; exit 1; }
M="$HOME/Desktop/HongMix/HongMix 2.6.4 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
(cd "$M/.." && shasum -a 256 -c SHA256.txt)
for n in 82 33 55 83; do git fetch -q origin pull/$n/head:pr$n; done
echo "heads: $(for n in 82 33 55 83; do git rev-parse --short pr$n; done | tr "\n" " ")"
for n in 82 33 55 83; do git merge --no-ff -q pr$n -m "Merge PR #$n by @otiumvisuals"; done
git apply "$M/2.6.4.patch"; git add Sources Resources tests docs
git commit -q -m "HongMix 2.6.4: PR follow-ups, build 221"
for d in Sources Resources tests scripts docs companion-module .github; do diff -rq $d $S/v264/$d >/dev/null && echo "same $d" || { echo "DIFF $d"; diff -rq $d $S/v264/$d | head -5; }; done
