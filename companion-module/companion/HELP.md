## HongMix

Control HongMix from Companion, with live feedback.

**In HongMix:** Settings › Network › Remote control on, allowed: "Devices on the network" ("Links only" blocks Companion). If you set an HTTP password there, enter it here too.

**In this connection:** the IP address of the HongMix Mac (127.0.0.1 when Companion runs on the same Mac), port 8088.

**Feedback:** *Push* (default) uses HongMix's live state connection (HongMix 2.9.5 or later): keys change the moment something changes in HongMix. If the connection drops, the module polls until it can reconnect, by itself. Older HongMix versions are polled automatically. *Polling only* asks every *Poll every* ms.

**Presets:** ready-made buttons for every input (Preview, Program), CUT / AUTO / FTB, overlays, recording and streaming, Video Cue (GO with a progress bar, the cue on air with its time left, every cue), MultiLayout scenes, Talent Cue (timer with a ring, messages, blackout), Changes direct live / On take, PTZ Track per camera (yellow while it follows someone), and Virtual PTZ (HongMix 3.0.0+: take, follow and select per Virtual PTZ input; pan / tilt / zoom, person A–D and presets 1–4 for the selected one). They follow what HongMix has: add an input, cue or scene and its button appears.

**Variables:** program / preview name and number, the next and the live Video Cue with time left, the Talent Cue timer and message, and a name per input, cue, scene and message.

**More Video Cue players:** Video Cue actions and feedbacks have a *Video Cue player* number (empty = 1). Player 2 and up get their own preset group ("Video Cue 2") and variables named `vc2_next_name`, `vc2_remaining`, `vc2_cue_1_name` and so on; player 1 keeps `vc_…`.

**Every API function:** besides the actions above, every HongMix API function has its own action, grouped by area ("Audio: SetVolume", "Transitions: Transition1–4" …), with fields for its parameters. Functions marked ⚠ can disturb a show (remove an input, reset, clear): their button only runs after you tick *Dangerous on air* on it. Functions that take a packed list are under "Any API function".

**More feedback and variables (HongMix 2.9.5+):** *Any state value* lights a key from any field of HongMix's state, e.g. `outputs.0.running` = `true` or `inputs.2.meterL` > `-20`. *Input: a state field is on* covers muted, tally, signal lost, playing and more. Variables: `state_…` for every top-level value, and `input_3_volume`, `input_3_meterL`, `output_1_running`, `bus_A_muted`, `hyperdeck_1_status` and so on.

**ME 2 (HongMix 2.9.6+):** turn ME 2 on in HongMix (Settings › ME 2, three steps) or with the action *ME 2: on / off*. Actions: ME 2 input to Preview / to Program, ME 2 Cut, ME 2 Auto, ME 2 overlays 1–4, ME 2 fade to black, Cut both, Auto both, ME 2 follow ME 1 / own, Master fade to black. Feedbacks: input on ME 2 Program (orange) / ME 2 Preview (green), ME 2 on, ME 2 FTB, Master FTB, ME 2 follows. Variables: `me2_on`, `me2_program`, `me2_preview` (and their `_name`). The preset page *ME 2* has 32 buttons: inputs 1–16 to ME 2 Preview, the ME 2 keys, and the both-ME / Master keys. While ME 2 is off, HongMix ignores ME 2 buttons and every ME 2 feedback stays dark. Turning ME 2 off is refused while an output, stream or recording shows it.

Anything else in the HongMix API: the action "Any API function".
