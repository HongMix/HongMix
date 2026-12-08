## HongMix

Control HongMix from Companion, with live feedback.

**In HongMix:** Settings › Network › Remote control on, allowed: "Devices on the network" ("Links only" blocks Companion). If you set an HTTP password there, enter it here too.

**In this connection:** the IP address of the HongMix Mac (127.0.0.1 when Companion runs on the same Mac), port 8088.

**Presets:** ready-made buttons for every input (Preview, Program), CUT / AUTO / FTB, overlays, recording and streaming, Video Cue (GO with a progress bar, the cue on air with its time left, every cue), MultiLayout scenes, Talent Cue (timer with a ring, messages, blackout), Changes direct live / On take, and PTZ Track per camera (yellow while it follows someone). They follow what HongMix has: add an input, cue or scene and its button appears.

**Variables:** program / preview name and number, the next and the live Video Cue with time left, the Talent Cue timer and message, and a name per input, cue, scene and message.

**More Video Cue players:** Video Cue actions and feedbacks have a *Video Cue player* number (empty = 1). Player 2 and up get their own preset group ("Video Cue 2") and variables named `vc2_next_name`, `vc2_remaining`, `vc2_cue_1_name` and so on; player 1 keeps `vc_…`.

Anything else in the HongMix API: the action "Any API function".
