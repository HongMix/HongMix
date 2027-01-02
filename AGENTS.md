# Rules for contributors and AI agents

Read `ARCHITECTURE.md` first. HongMix is used live: a regression during a show is the worst outcome, so keep changes small and behavior-neutral unless asked.

## Build and test
- Build with `bash scripts/build-cli.sh` (no Xcode project). Do not edit files while it runs.
- Run `bash scripts/test-all.sh` (add `--quick` to skip slow media tests) and `python3 -I scripts/check-i18n.py` before every PR. C core changes: also `bash scripts/test-sanitizers.sh`.
- Add a test for new logic. Pure logic goes in its own file without UI imports so `tests/<name>/run.sh` can compile it alone.

## Swift / SwiftUI
- Use `@ViewState`, never `@State`: the Command Line Tools build cannot expand the `@State` macro.
- No SwiftUI `.shadow` in the main window (it costs frames on the render path).
- No slow syscalls (file, volume, network lookups) in a SwiftUI `body`; compute elsewhere and cache.
- Do not make the main thread wait: UI stalls are visible to the operator and measured.

## Real-time threads
- Nothing that runs on the render thread or an audio I/O callback may allocate, take a contended lock, do file/network I/O or block. Use preallocated buffers and the lock-free rings (`mc_audio_ring.c`, `RealtimeAudioRing`).
- C core callbacks arrive on the core's own threads; keep them short and thread-safe.

## Behavior and compatibility
- A behavior change that could surprise a live operator goes behind an option, default off (old behavior stays the default).
- Keep project files and saved settings backward compatible: new fields optional with defaults; never rename or drop old keys without a migration.
- Each improvement bumps the last version digit (user chooses the number).

## Strings
- New UI text: `L("한국어")` plus an English entry in `Resources/en.json`. The other languages (`nl.json`, `fr.json` …) may follow later: a missing text is shown in English. US spelling. `scripts/check-i18n.py` must pass.
- Read new English strings in every build; take Korean and English screenshots separately for releases.

## Process
- Do not push, tag or release without the owner's go-ahead. Contested changes from contributors become options.
