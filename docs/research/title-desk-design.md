# Title Desk: design

> **2.9.6 (approved by 승훈, 14-12-2026), what shipped differs from the draft below:**
> - **One section per title input** (e.g. "5 · Lower third"), not user-made groups such as names / standings. A
>   section's cards are that input's pages (other text, or one card per data row). A new section takes the first
>   free overlay. AR follow is an experimental option of a title input (shown only in builds with AR follow).
> - The window opens on a **gallery**: thumbnails with the real text (drawn once per edit, cached, never per frame),
>   page numbers, tally borders (red = Program, green = NEXT), search, filters and a size slider. A click opens the
>   **desk** view (PREVIEW | PROGRAM, fields, data rows) with that card as NEXT.
> - Keys while the desk is in front: **F1 TAKE · F2 OUT · F3 NEXT** (option, on), Space / Esc / arrows, digits + ↩ =
>   card by number, ⌘↩ UPDATE (edited on-air text live). Double-click = stage + TAKE is an option, off by default.
> - API: TitleDeskSelect / Take / Toggle accept a page number or a card name; new TitleDeskUpdate.

A window for the title operator. It works like a downstream key (DSK): one overlay channel belongs to the
desk. The operator prepares a rundown, checks each title over the live picture, and takes it on air.
Status: design, nothing built. Date: 13-12-2026.

## What already exists (reuse, don't rebuild)

| Need | Already in HongMix |
|---|---|
| Title graphics with named fields | GT titles (`Titles.swift`, `TitleTemplates.swift`), gallery, editor |
| Off-screen title drawing | `TitleRenderer.draw(_ doc:in:width:height:anim:)`: can draw a title with *staged* text without touching the input |
| Data rows to title fields | Data Sources (`DataSources.swift`): CSV, Excel, JSON, XML, Google Sheets, row stepping, title links |
| In/out with an effect | Overlays 1–8 (`OverlayInputNIn/Out`, cut/fade/zoom/slide) |
| AR follow | `ARFollowAuto` / `ARFollowPosition` / `ARFollowStop` |
| Cue list with a token web remote | Video Cue (`VideoCueWindow`, `VideoCueRemote`: `/videocue?key=`) |
| Program picture in a browser | `WebStream`: `/stream.mjpg?source=program&fps=&w=`, one encoder per feed, skips frames for slow Wi-Fi |
| Live monitor in a window | `MonitorView` |

So the desk is mostly a new **rundown + staging layer** on top of existing parts. The only new engine piece is the
staging rule below.

## The one rule that makes it safe

**Text you edit in the desk never reaches the title input until TAKE.** Each rundown item keeps its own
field values. The PREVIEW draws them off-screen (`TitleRenderer.draw`) over the live Program picture. At TAKE the desk
writes the values into the title input and keys it in.

If the next item uses the **same title input** that is on air, TAKE does: key out → write text → key in
(the normal "take next" of a broadcast CG). A cross-fade between two lower thirds of the same design needs a
second copy of that title. The desk can make one itself (A/B), behind an option.

## States (per overlay)

```
            select / edit (any state)
                 │
 ┌──────────┐  TAKE   ┌──────────┐  TAKE OUT / timer  ┌───────────┐
 │  CLEAR   │ ──────▶ │ ON AIR   │ ─────────────────▶ │ ANIMATING │──▶ CLEAR
 │(nothing  │         │ item N   │                    │   OUT     │
 │ keyed)   │ ◀────── │          │ ── TAKE (next) ──▶ │ OUT → IN  │──▶ ON AIR item N+1
 └──────────┘  OUT    └──────────┘                    └───────────┘
       ▲                   │ edit item N while on air
       │                   ▼
       │             ON AIR + "changed" (amber dot on the item; UPDATE applies the text live, no out/in)
       │
   overlay taken by someone else (key, Stream Deck, web remote) → desk shows ON AIR (external), no conflict
```

Per rundown item: `ready` · `on air` · `played` (dimmed, still re-takeable) · `missing input` (red) ·
`data missing` (a linked column is empty: amber).

The desk **follows the real overlay state**: the engine is the truth. A take from a Stream Deck or the web
remote shows in the desk at once. The desk never keeps its own copy of "on air".

## Screen layout (macOS window, min 1100×700)

**Everything on one screen.** The rundown is split into **groups** by kind of title: Names, Standings
(interim / final), Programme, Sponsors… Each group is a column of cards. Each group has its own overlay. By default
all groups share one overlay (the DSK): taking "Final standings" replaces the name title on air (out → in).
Give a group another overlay and its titles can be on air **at the same time** as the others (for example the
scoreboard bug in a corner while names come and go).

```
┌ TITLE DESK   Effect [Fade 300 ms]                       ● ON AIR  Ov2: "12 Emma de Vries"  Ov3: Score ┐
├─────────────────────────────────────────────────────┬──────────────────────────────────────────────┤
│ NAMES   ov 2 ▾     STANDINGS  ov 2 ▾  PROGRAMME ov 2│  PREVIEW (next, over live)  PROGRAM (live)    │
│ ┌──────────────┐   ┌──────────────┐   ┌───────────┐ │  ┌────────────────────┐   ┌──────────────────┐│
│ │● 12 Emma     │   │ Interim      │   │ Today     │ │  │  ▬▬ 14 Tom Bakker   │   │ ▬▬ 12 Emma de V. ││
│ │  14 Tom  NEXT│   │ after round 1│   │ 13:00 …   │ │  └────────────────────┘   └──────────────────┘│
│ │  15 Lisa     │   │ Final        │   │ Next up   │ │  EDIT  14 Tom · Lower third                    │
│ │  data ◀14/62▶│   └──────────────┘   └───────────┘ │  Name [14 Tom Bakker      ]  row 14 ▾          │
│ └──────────────┘   SCORE  ov 3 ▾  [● ON ]           │  Line [Stal De Heuvel     ]   Show for [8 s ▾] │
│                    SPONSORS ov 4 ▾  …               │                                                │
├─────────────────────────────────────────────────────┴──────────────────────────────────────────────┤
│  [ ◀ PREV ]          [         T A K E   (space)          ]          [ OUT (esc) ]       [ NEXT ▶ ] │
└────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

- **One click** selects a card as NEXT (PREVIEW shows it); **TAKE** puts it on its group's overlay.
  **Double-click** a card = select + TAKE in one go (option, on).
- **OUT** takes out what the selected card's overlay shows. **⇧Esc** = all titles out.
- A group can be a **toggle** instead of a list (Score, a logo bug): one ON/OFF button, no rundown.
- A card on air has a red bar; NEXT a green outline (same colours as Program and Preview).
- Groups can be collapsed and reordered. Number keys 1–9 jump to a group.

**Hierarchy** (what the eye finds first):
1. **TAKE bar** (bottom, full width, TAKE twice as wide as the others) and the **on-air pill** per overlay (top right, red).
2. **PREVIEW | PROGRAM**, side by side, the same size, labels as on the main window (green PREVIEW, red PROGRAM).
3. The groups with cards. The edit panel sits under the monitors.
4. Data and settings: smallest, out of the way.

**Look**: same tokens as the main window (dark panels, tally red/green, mono for numbers). TAKE red when
the next take puts something on air, grey when nothing is ready. No new colours.

**Narrow window (< 1100)**: the groups become one list with group headers, the monitors stack, the TAKE bar stays.

## Micro-interactions

| Trigger | Response |
|---|---|
| Click an item | Selects it as NEXT: PREVIEW redraws within one frame. Program is untouched. |
| Type in a field | PREVIEW updates while typing. Item gets an amber "edited" dot if it is on air. |
| Space / TAKE | Next item on air (out → in if needed). The selection moves on by itself to the item after (option "auto-advance", on). |
| Esc / OUT | Key out with the channel's effect. A second Esc during the animation: cut out at once. |
| ⌘↩ UPDATE | Only when the on-air item was edited: writes the text live, no out/in. |
| ↑ / ↓ | Move the selection (NEXT) through the rundown. |
| ← / → in a data-linked item | Previous / next data row. PREVIEW shows it at once. |
| Drag items | Reorder the rundown. Drop a data row on the rundown: a new item filled with that row. |
| "Show for 8 s" | After TAKE a thin progress line runs under the on-air pill; at the end the item goes out by itself. |
| AR item | TAKE also starts `ARFollowAuto` on the chosen camera; OUT stops it. The item shows ◎ while it follows, ◌ when lost. |

Keys only act while the desk window has focus, and **never while a text field is being edited** (there,
space is a space). The main window's shortcuts stay as they are.

## Feedback

- **On-air pill**: red, with the text of what is on air. Grey "CLEAR" when nothing is on air.
- **Tally on the item**: red bar = on air, a green outline = NEXT. These are the same colours as Program and Preview.
- **TAKE press**: the button flashes once (100 ms). The pill changes when the engine confirms, not when you click, so it never shows "on air" for something that is not.
- **Data**: a row with an empty linked column shows that field amber in EDIT, with "empty in data" written next to it.

## Errors (prevent first, then tell, then recover)

| Situation | What the desk does |
|---|---|
| Title input deleted | Item turns red "input missing". TAKE skips it, with a short line in the TAKE bar. |
| Overlay channel used by something else (a different input keyed there) | Pill: "Overlay 2 in use by Logo". TAKE replaces it after one confirm. |
| Data file gone or Google Sheet offline | Last loaded rows stay usable. Shows "data from 14:02 (offline)". Never empties fields on air. |
| Text too long for the field | PREVIEW shows it as it will look (the existing auto-shrink). A red edge if it is still cut off. |
| Take during an out animation | Queued: it goes in as soon as the out is done. No double keys. |
| Web remote loses its connection | Page shows "connection lost", buttons disabled. Nothing on air changes. |

## Loading

- Opening the desk: instant (rundown from the project).
- Data source loading: the rows list shows a spinner. Items keep their last values until new rows arrive.
- PREVIEW: drawn on a background queue. When it can't keep up, it skips to the newest text (never on the
  render thread, never blocking main: AGENTS.md).

## Web remote (iPad / phone)

Same model, same token pattern as Video Cue: `/titledesk?key=TOKEN`. The key gives access to the desk only.

```
iPad (landscape)                              Phone (portrait)
┌────────────────────────┬───────────────┐    ┌───────────────────┐
│ PROGRAM (mjpeg, 10 fps)│ ● ON AIR Emma │    │ ● ON AIR  Emma    │
│                        ├───────────────┤    │ PROGRAM (5 fps)   │
├────────────────────────┤ NEXT: Tom     │    ├───────────────────┤
│ 1 Emma ●               │ [edit fields] │    │ NEXT: 14 Tom      │
│ 2 Tom  ◀ next          │               │    │ [ T A K E ]       │
│ 3 AR name              │ [  T A K E  ] │    │ [OUT]   [◀] [▶]   │
│ …                      │ [OUT] [◀] [▶] │    │ rundown ▾         │
└────────────────────────┴───────────────┘    └───────────────────┘
```

- **Program picture remotely: yes, it can.** The existing MJPEG stream already does this (the web
  remote shows it). Latency on a local network is about 100–300 ms, fine to check a title but not for
  lip sync. Outside the network it needs the existing remote access (or a VPN / Tailscale).
- **Remote PREVIEW** (the next title over program): HongMix composites that frame and sends it as
  a second MJPEG feed (`source=titledesk`), only while someone watches.
- Text edits from the remote are staged in the same way and go on air only at TAKE.

## API (Stream Deck / Companion)

`TitleDeskTake`, `TitleDeskOut`, `TitleDeskNext`, `TitleDeskPrevious`, `TitleDeskSelect Value=n`,
`TitleDeskUpdate`, and state in the XML (`<titledesk overlay= onair= next= />`) for button feedback.

## Build order

1. **Desk core**: rundown of items (title input + staged field values), PREVIEW drawn off-screen over Program,
   TAKE / OUT / NEXT on one overlay, keys, saved in the project. *Usable on its own.*
2. **Data**: link a data source to an item, row picker, a new item per row, "empty in data" warnings.
3. **Extras**: show-for timer, AR items, A/B copy for cross-fade, UPDATE.
4. **Web remote + API**: `/titledesk?key=`, Program + PREVIEW feeds, Companion actions/feedback.

## Decisions (owner, 13-12-2026)

1. **One desk, all title kinds on one screen** (names, interim/final standings, programme, sponsors…) as groups.
   Groups share one overlay by default (a new take replaces the old one); a group with its own overlay can be on air at the same time.
2. **The rundown is saved in the project**, and it can also be **exported and imported** as a separate file (`.hmrundown`, JSON)
   for the next event.
3. **The remote works on the local network only.** Use from a distance goes through the user's own VPN or Tailscale, not via a server of ours.
