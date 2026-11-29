# HongMix 2.5.1 — verification

- Release build: 210. Version 2.5.0 was not published.
- Regression on the operator project: Program drops 0/0/0 (idle / 20 fades / 10 cuts), launch pop 0. GPU 14.6%, compared with 14.4% for 2.4.3 (within measurement noise).
- Feature performance was measured before PR #41 and #39 were added: bus sends with Master compressor/EQ, 720p half-rate direct-input recording, and 1080p59.94 Program recording without overlay 1 all produced zero Program drops. Recorded audio/video durations matched.
- Noise reduction: sustained music stayed within +0.9 dB over 60 seconds; speech changed +0.2 dB; noise after silence was reduced by about 12 dB after roughly 10 seconds; invalid samples recovered. Measured cost was 0.18% of real time.
- Translation, core, MultiView, MultiLayout, Video Cue, noise-reduction, data-source, installer and signing checks were run for the final source/build pass.
- No crash was observed. The operator project, settings and incident records were restored after testing.

## Limits

- The remote links were reviewed in code but were not directly exercised over HTTP.
- The Color Adjust screen and visual results for the ticker, Replay AI waiting and MultiLayout AUTO timing changes were not visually confirmed in this pass.
- Feature performance measurements above predate PR #41 and #39; the final regression and packaging checks include the final source.
