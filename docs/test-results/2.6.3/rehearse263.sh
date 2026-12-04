cd "$1"
git fetch origin && git checkout main && git status --short && git rev-parse --short HEAD   # must print 73bb587 (= origin/main)
M="$HOME/Desktop/HongMix/HongMix 2.6.3 배포/merge"
export GIT_AUTHOR_NAME="Seunghoon Hong" GIT_AUTHOR_EMAIL="176268839+HongMix@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
(cd "$M/.." && shasum -a 256 -c SHA256.txt)                                  # three lines OK, else stop
for n in 74 79 76 77 78 75 57 80 81; do git fetch origin pull/$n/head:pr$n; done
res() { git merge --no-ff --no-commit pr$1; }                              # conflicts expected; files copied next
git merge --no-ff pr74 -m "Merge PR #74 by @otiumvisuals"
for n in 79 76 77; do res $n; cp "$M"/pr$n/en.json Resources/; git add Resources/en.json; git commit -m "Merge PR #$n by @otiumvisuals"; done
res 78; cp "$M"/pr78/en.json Resources/; cp "$M"/pr78/AboutView.swift Sources/App/UI/
git add Resources/en.json Sources/App/UI/AboutView.swift; git commit -m "Merge PR #78 by @otiumvisuals"
res 75; cp "$M"/pr75/en.json Resources/; git add Resources/en.json; git commit -m "Merge PR #75 by @otiumvisuals"
res 57; cp "$M"/pr57/en.json Resources/; cp "$M"/pr57/AboutView.swift Sources/App/UI/; cp "$M"/pr57/HongMixApp.swift Sources/App/
git add Resources/en.json Sources/App/UI/AboutView.swift Sources/App/HongMixApp.swift; git commit -m "Merge PR #57 by @otiumvisuals"
res 80; cp "$M"/pr80/en.json Resources/; cp "$M"/pr80/AboutView.swift Sources/App/UI/
git add Resources/en.json Sources/App/UI/AboutView.swift; git commit -m "Merge PR #80 by @otiumvisuals"
res 81; cp "$M"/pr81/en.json Resources/; git add Resources/en.json; git commit -m "Merge PR #81 by @otiumvisuals"
git apply "$M/2.6.3.patch"; git add Sources Resources tests
git commit -m "HongMix 2.6.3: PR follow-ups (no per-frame cost when off, sharp zoomed monitors, safety fixes), build 219"
