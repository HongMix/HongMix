# API naming consistency (2.9.5)

HongMix keeps every function name it has ever accepted: scripts, Stream Deck pages and MIDI maps depend on them.
Where names are inconsistent, **an alias is added; nothing is renamed or removed.** Aliases are listed in
`functions.json` (`aliases`) and in [FUNCTIONS.en.md](../FUNCTIONS.en.md).

## Spelling: Colour / Color
vMix uses British spelling in some names. Both spellings work:

| vMix name | Also accepted |
|---|---|
| `SetTextColour` | `SetTextColor` |
| `SetColor` | `SetColour` |
| `SetBusColor` | `SetBusColour` |
| `ColourCorrectionReset` | `ColorCorrectionReset` (2.9.5) |

## Toggles
vMix's own pattern is kept per family; no extra names are made:

- `…OnOff` for settings (`LayerOnOff`, `PluginOnOff`, `CaptionLabelOnOff`, …)
- `StartStop…` for things that run (`StartStopRecording`, `StartStopStreaming`, `ClockStartStop`, …)
- `…ShowHide` for windows (`AudioMixerShowHide`)
- `…Toggle` in HongMix-only families (`ModuleToggle`, `RemoteStudioToggle`, `PTZTrackToggle`, `HyperDeckRecordToggle`)

## Numbers
Inputs, overlays, transitions, stingers, buses' outputs and players are **1-based** (as in vMix). The one exception,
`SelectIndex`-style values documented as "index (0-based)", says so in its parameter text.

## State fields
`/api/state` keeps `/companion.json`'s field names as they are (camelCase, 1-based numbers, `0` = none) and only adds.
Levels are in dBFS (`-90` = silence). Field names are never renamed; a changed meaning gets a new field.

## Checking
`bash tests/apifunctions/run.sh` fails when a function in the code has no entry, an entry has no function, or a
typed field (`args`, `category`, `state`, `safe`) is out of step with the entry's text, or `/api/state` lacks a
field a module relies on.
