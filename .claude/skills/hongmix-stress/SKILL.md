---
name: hongmix-stress
description: Run HongMix's automatic stress tests over the HTTP control API: quick (15 min representative 1080p50 production), stress (step up the load to find the capacity limit) or soak (8 hours of switching and record start/stop cycles). Use when asked to stress-test, soak-test, load-test or check the stability / performance of a HongMix build, or before a release.
---

# HongMix stress tests

`scripts/stress/hongmix_stress.py` drives a running HongMix through its HTTP API (port 8088), measures it and judges the result against `scripts/stress/criteria.json`. The exit code is the verdict: **0 = passed, 1 = a criterion failed, 2 = could not run**. A log line saying "done" proves nothing.

## Before you start

1. Build the app to test (`bash scripts/build-cli.sh`); the runner tests `build/cli/HongMix.app` unless `--app` says otherwise.
2. Remote control must be on in that build's settings (Settings › Network › Remote control), or the API does not answer.
3. Tell the user: the runner quits HongMix, backs up their `last-session.bmix`, runs on a separate test project and puts their session and hardware-look setting back afterwards. The Mac is busy for the length of the profile; fullscreen output windows open and close.

## Run

```bash
python3 scripts/stress/hongmix_stress.py --profile quick            # 15 min
python3 scripts/stress/hongmix_stress.py --profile stress           # until it breaks (max 15 steps of +2 1080p50 clips)
python3 scripts/stress/hongmix_stress.py --profile soak             # 8 h; --minutes shortens it
python3 scripts/stress/hongmix_stress.py --profile quick --seed 42  # replay the same action sequence
```

Run long profiles in the background and wait for them to finish; don't poll.

Check the runner's own logic first when you change it: `python3 -m unittest discover tests/stress`.

## What it does

- **Preflight:** app bundle and version, ffmpeg / ffprobe, 20 GB free disk, API answer after launch, test project really open (1080p50, no inputs), inputs added and looping.
- **Test project:** 1080p50 with a local record folder (`build/stress/<run>/recordings`) and an NDI output named "HongMix Stress".
- **Inputs** (synthetic media from `scripts/make-test-media.sh`, cached in `build/stress/media`): H.264 1080p50 / 1080p29.97 / 720p59.94, HEVC 2160p30, ProRes 4444 alpha lower third, a WAV tone, a PNG logo, an SRT listener fed by a local ffmpeg caller, and an NDI input that receives HongMix's own NDI output.
- **Actions** follow a schedule made from the seed: cuts, fades, overlay 1 (lower third) and 2 (logo), tool windows (Replay, Scopes, Audio Mixer, Talent Cue, Video Cue, MultiView, Rundown) opened and closed, fullscreen on/off, record start/stop cycles, SRT and NDI source loss and recovery, a stretch with the hardware look off (the look is read at launch, so that means a restart).
- **Samples every 2 s:** render avg/max ms, dropped-frame counter, UI stalls, CPU % and RSS of the HongMix process, audio mix underflows + audio-output underflows, audio and SRT buffer lengths, output reconnects, clip positions, signal-loss flags.
- **After the run:** baseline / load / recovery per phase, clips checked to keep moving in every 30 s window, every recording checked with ffprobe and a full decode (`ffmpeg -f null`).

## Reading the result

`build/stress/<run>/report.md` (human), `summary.json` (machine), `events.jsonl` (every action and sample with timestamp and seed).

- **FAILED** lists each criterion with the measured value. A criterion with no measurement fails too.
- **NOT TESTED** is always listed: A/V sync and an external picture check have no real measurement here. Never report them as passed.
- **SKIPPED** lists hardware tests that weren't possible (DeckLink; NDI if the loopback couldn't be set up).
- On failure the recordings and logs are kept; on success the recordings are deleted unless `--keep`.

## Rules

- Do not change product code to make a run pass. A failure is a finding: report it with the numbers, then investigate (skill `diagnosing-bugs`).
- Tighten or loosen limits only in `criteria.json`, and say so in the report.
- Report the seed with every result so it can be replayed.
