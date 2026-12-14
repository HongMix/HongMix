# Audio Player: design

A simple music player for a show (walk-in music, breaks, background). Tools › **Audio Player** window and an
**Audio Player** module in the module dock, both in the Video Cue look. Its sound is one mixer strip,
input **Audio Player** (volume, mute, buses, EQ live there, not in the player).

## States

```text
            add files                      ▶ / double-click / Enter
  EMPTY ───────────────▶ STOPPED ─────────────────────────────▶ PLAYING
    ▲   remove last        ▲  ▲                                   │  │ ▲
    └──────────────────────┘  │ ■ (fade 0.3 s)  ◀─────────────────┘  │ │ track end / ⏭ / double-click other
                              │                                      │ │   → CROSSFADING (both decks) → PLAYING
                              │            ⏸  ┌──────────────┐  ▶     │ │
                              └── ■ ───────── │   PAUSED     │ ───────┘ │
                                              └──────────────┘          │
  end of list, repeat off ─────────────────▶ STOPPED (selection back on track 1) ┘
```

- Loading a project or adding files never starts playback (live safe).
- **Stop** fades out in 0.3 s (no click), position back to the start of the track.
- **Pause** fades out in 0.05 s and keeps the position; **Play** resumes there.
- **Crossfade** (0–12 s, default 3 s; 0 = straight cut, no gap): the next track starts that many seconds before the
  current one ends; equal-power curves. Manual ⏭ / double-click crossfade too.
- **Previous**: more than 3 s into the track → restart it; otherwise the track before.
- **Repeat**: off → all → one (one key, cycles). One = the track loops (crossfade into itself).
- **Shuffle**: a random order of all tracks, made when turned on / when the list changes; no track twice until all
  played; the playing track stays. Turning it off keeps playing and continues in list order after the current one.

## Layout (module, ≥ 250 pt; window is the same with more room)

```text
┌───────────────────────────────────────────┐
│ Song title (bold)                 −2:31   │  remaining: big monospaced, red under 10 s
│ ▬▬▬▬▬▬▬▬●────────────── 1:12 / 3:43       │  seek bar (drag = seek)
│ NEXT  Other song (preview green)          │
├───────────────────────────────────────────┤
│ ▶  1  Walk-in.mp3                  3:43  │  rows: play key, number, name, length
│ ▮▮ 2  Song title.m4a               3:43  │  playing row: red; next: green tint
│    3  …                                   │  drop files / folders here
├───────────────────────────────────────────┤
│ ⏮  ▶/⏸  ■  ⏭     🔀  🔁/🔂   ⇄ 3 s       │  transport · shuffle · repeat · crossfade
└───────────────────────────────────────────┘
```

Keys use `replayKey`: lit accent when on (shuffle, repeat), play = `Theme.quickPlay` like GO.

## Gestures

- Drag audio files / folders from Finder onto the list: inserted where dropped (folder = its audio files, sorted by
  name); other files ignored with a short note.
- Drag rows to reorder. Delete / ⌫ removes the selected rows (right-click › Remove too). Removing the playing track
  stops it (fade).
- Click = select; double-click = play now (crossfade if something plays). Space = play / pause while the window is key.
- Seek bar: click or drag.

## Feedback and errors

- Playing row red with a pause glyph; next row green tint; remaining time red under 10 s.
- A file that is gone or can't be decoded (MediaProbe): row greyed with ⚠ and the reason as help; it is skipped.
  If every file fails: STOPPED with "No playable files".
- The mixer strip meters show the sound; the module shows no level of its own.

## Saved

In the project (`audioPlayer`, optional): tracks (paths), shuffle, repeat, crossfade. Not saved: position, playing.

## Out of scope (v1)

Several players, playlists, per-track gain / in/out points, waveform, ducking (the mixer has it), API beyond
play / pause / stop / next / previous.
