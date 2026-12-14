# ME 2 tests against a running HongMix (API on port 8088)

Both scripts change the session (they add colour inputs, record a few seconds) and clean up after
themselves. Back up `~/Library/Application Support/HongMix/last-session.bmix` first.

- `python3 tests/me2/api_test.py <tmpdir>`: ME 2 and the Master Overlays through the vMix-style API
  (`Mix=1`, `MasterOverlay1In`, `MasterFadeToBlack` …). Every record output is routed to ME 2 and the
  centre pixel of each recording is compared with the Program snapshot.
- `python3 tests/me2/restore_test.py <tmpdir> setup`, quit HongMix, start it again, then
  `python3 tests/me2/restore_test.py <tmpdir> check`: ME 2 and the Master Overlays survive a restart.

Needs `ffmpeg` and at least one record output.
- `python3 tests/me2/stinger_test.py <4 s clip>`: ME 2's stinger (Stinger1 Mix=1, SetME2Stinger): cut point, end,
  ME 1 untouched, the clip refused on ME 1 while ME 2 plays it, XML.
- `python3 tests/me2/routing_test.py <4 s clip with audio>`: follow ME 1, destination per input,
  CUT both, back after the end, Auto Play / Auto Restart across MEs.
- `python3 tests/me2/audio_test.py <quiet tone clip> <tone clip 6 dB louder>`: ME 2's audio follow video on
  its own bus (Bus A), Master keeps ME 1's, no double counting.
- `python3 tests/me2/ftb_audio_test.py …` (same clips): ME 1 / ME 2 / Master FTB on recorded audio. Needs
  "Record" recording Master as .mp4 and "Record 2" recording Bus A as .mov. The XML meters show the
  level before fade to black, so FTB is measured on the recordings.
- `python3 tests/me2/regress_me2.py` (2.9.6, start with ME 2 off): the release's ME 2 function cases — off by default,
  the off-guard (`ME 2 off` for every ME 2 / Master command), ME2On/Off/OnOff, `Mix=1` on PreviewInput / Cut / Fade /
  CutDirect / OverlayInputN / FadeToBlack, CutBoth, Follow/Own, Master overlay + FTB, `me2Tally` and Master tally,
  the in-use refusal (`Value=Force`). Never starts or quits HongMix.
