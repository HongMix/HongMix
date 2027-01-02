<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 8. Titles and MultiView

## Adding a title

1. Choose **Add Input › Title**.
2. Pick a template from the gallery (lower third, full screen, LIVE/social/logo, countdown, clock, scoreboard, ticker and more). Designs you made yourself are marked ★.
3. After **OK**, put it on an overlay with **1–8** on the tile.

## Editing text and design

1. In the input's ⚙ menu, choose **H Title Editor…**.
2. Type text into the fields. In the large preview, drag text and boxes to change position and size.
3. Color, gradient, shadow, outline, font, and in/out effects (fade, slide, wipe, pop).
4. Add or remove fields.

- **Save current text as a preset**: make one preset per guest and step through them during the show.
- **Save as My Template…** adds it to the Add Input gallery; **Export to File…** shares it with another Mac.
- API example: `SetText Input=3 SelectedName=Headline.Text Value=Hello`

## Countdown titles

A countdown starts running the moment it goes to Program or an overlay. To turn that off, clear **Start automatically when put on Output/an overlay** in the countdown settings. Start, pause and stop also work from the web remote.

## Scoreboard

The **Add Input › Title › Scoreboard** template shows score, period and game clock. Turn on **Settings › Appearance › Modules layout (experimental)** and add the scoreboard module from **View › Modules** to update the score right between the inputs and the mixer. API: `Scoreboard*` functions.

## Data Sources

<img src="../../screenshots/2.9.0/datasources-en.png" width="640" alt="Data Sources">

<img src="../../screenshots/3.0.0/06-data-link-popover-en.png" width="360" alt="Field link popover — link a title field to a data column">

<img src="../../screenshots/3.0.0/07-data-title-desk-next-row-en.png" width="640" alt="H Title Desk — a frozen on-air title with the next row waiting">

In **Window › Data Sources**, read Excel, CSV, JSON, XML/RSS, text and Google Sheets and link them to title fields. When the data changes, the titles change with it.

### Add a source

1. Under **New Data Source**, enter a **Name** and a Google Sheets link, a URL, or a file path, then click **Add**.
   - **Choose File…** takes CSV, TSV, Excel (.xlsx), JSON, XML, RSS and Atom files. The source is added right away with its format set (3.0.1).
   - You can also **drag files onto the window**. For a JSON or XML file, **Find Path** opens right away.
2. Select the source on the left and check its settings:

| Setting | What it does |
|---|---|
| **Format** | **Auto**, **CSV / TSV**, **Excel (.xlsx)**, **JSON**, **XML / RSS**, **Text (one line = one row)** |
| **Sheet / path** | Excel: sheet name or number (empty = first sheet). JSON: the keys down to the array (for example `data.items`). XML: the repeating element (for example `item`). Empty = automatic |
| **Refresh interval** | How often the source is read again (1–3600 s). **Refresh Now** reads it at once |
| **First row is a header** | The first row gives the column names (CSV, Excel, text, JSON tables) |
| **Rows ↔ columns** | For sheets laid out as "name \| value" lines: the first column becomes the column names |

- A Google Sheet is only readable if it is shared as **Anyone with the link**.
- Google Sheets addresses work as a share link (`…/edit?usp=sharing`), a tab link (`…/edit#gid=…`) or a Publish to web link (`…/pub…`). Pick the tab to read from the **Tab** menu (no tab in the address = first tab).
- When a source can't be read, the status says why: tab (gid) not found, sheet not shared, address not found (404), file not found, or JSON/XML can't be read.

### Find Path (3.0.1)

<img src="../../screenshots/3.0.1/finder-json-en.png" width="640" alt="Find Path — JSON tree and table preview">

For JSON, XML and Excel you can click to pick the **Sheet / path** instead of typing it.

1. Click **Find Path…** next to **Sheet / path**.
2. In the tree on the left, click a **green array** (for XML, a **repeating** element). The right side previews **rows × columns** and the first three rows. Clicking something that isn't an array picks the array above it.
3. Click **Use This Path**: the field is filled in and the source reloads right away.

- For Excel, the sheets are listed with their row counts.

<img src="../../screenshots/3.0.1/finder-xlsx-en.png" width="480" alt="Find Path — Excel sheet list">

### Link columns to title fields

Under **Title links (column → title field)**, pick the **Title** input, what to fill, the title **field**, then click **Link**.

| Fill | Value from the cell |
|---|---|
| **Text** | The text. **Format** can wrap it: `{0}` = this column's value, `{column name}` = another column of the same row (for example `Name: {0}`) |
| **Image** | A file path or URL (a bare file name is looked for next to the source file) |
| **Color** | `#RRGGBB` |
| **Visible** | Empty, `0`, `false`, `no`, `off` or `hide` hides the field |
| **Table** | The whole source into a table field; **Highlight selected row** or **No highlight** |
| **All rows (ticker)** | Every row of one column joined with a **Separator**, for a scrolling ticker |

- **Row**: **Selected row** follows the row you step through; **Fixed row** always reads one row number.
- With **Selected row**, the ± stepper reads a few rows below or above (for "next up" lists, or standings built from several fields).
- When the sheet has real column names, a link follows its column by name even if columns move.

### Link a title field to a column (3.0.0)

Open the title (**double-click the title input**, or **H Title Desk** › card › edit). The **data bar** under the preview shows the source the title reads, **Row n/N**, **◀ ▶** and **⟳**.

1. **Add a source** in **Window › Data Sources**. Try the examples `docs/examples/players.csv` and `players.json` (JSON path `players`).
2. **Click the 🔗 button** at the right of a field row, **or click a text box on the preview**. A popover opens:
   - **Data source**: pick the source (or **Direct input** to unlink).
   - **Column**: the column to show. The **Current value** box shows the real value of the current row and the preview changes at once.
   - **Template**: mix several columns and text, for example `{{country}} · {{chips}}`. **Insert column** adds a `{{column name}}`.
   - **Thousands separators**: `1234567` reads `1,234,567` (numbers only; other text stays).
   - **Unlink** goes back to direct input; the text on screen stays.
3. **Step through the rows** with **◀ ▶** (the title changes immediately), or with the API.

Two safety options sit in the data bar (per source):

- **Freeze while on air**: while a title that reads the source is on air its text does not change. The new row (or new data) is applied when the title goes off air. The bar shows **On air · frozen**, and **Next: row N · applied when it goes off air** with an **Apply now** button (asks first). API: `TitleApplyPendingRow`.
- **Keep last value on error**: on (default) a failed refresh keeps showing the last good value. Off: the linked text goes blank.

A light shows how fresh the data is: green **Fresh**, amber **Stale 1m** (no good read for 3 refresh intervals, at least 10 s), red **Error** (the last refresh failed).

In the **H Title Desk** every card with data shows `🔗 source · row n/N`, a lock when frozen and an amber warning with the age when stale. **◀ ▶** on a card move its row; **Refresh data** in the header reads every source again.

API: `DataSourceRefresh` (Value=name; empty = all), `DataSourceFreezeOn` / `Off` / `OnOff`, `DataSourceKeepLastOn` / `Off` / `OnOff`, `TitleBindField` (Input, SelectedName=field, Value=name,column, Format=`{{country}} · {{chips}}`, NumberFormat=true), `TitleUnbindField`, `TitleSetRow` / `TitleNextRow` / `TitlePrevRow` (Input=title). The state lists each source with `stale`, `failed` and `ageSeconds`. Companion: actions for next / previous row, refresh and freeze toggle, a **stale** feedback and variables.

### Step through rows during the show

- **Previous Row** / **Next Row** move the selected row; the window shows **Selected row: n / N**.
- **Auto next row** steps on its own every **Gap** seconds (1–600). **Loop** goes back to the first row after the last one (off: stops on the last row).
- API (Value = the source name): `DataSourceNextRow`, `DataSourcePreviousRow`, `DataSourceSelectRow` (Value=Name,,Row, counted from 0), `DataSourceAutoNextOn` / `Off` / `OnOff`. Also: `DataSourceLoopOn` / `Off` / `OnOff` and `DataSourceTransposeOn` / `Off`.

> [!TIP]
> **Use it when** you need changing data, such as election results, sports scores or a sponsor list, as a lower-third ticker. A Google Sheet is only readable if it is shared as **Anyone with the link**.

## MultiView

<img src="../../screenshots/2.9.0/multiview-en.png" width="640" alt="MultiView editor">

MultiView is a monitor picture that gathers several sources on one screen. You can make several and send each to a different monitor or output.

1. Open the editor with **MultiView** on the bottom bar. Make another with **New MultiView**, and use **Duplicate** / **Delete** (the first one can't be deleted; if an output uses it, change that output's source first).
2. Under **Layout**, pick 2+8, 8+2, big left, big right, 2×2, 3×3 or 4×4.
3. Click a cell and in the popup choose what it **Shows** (Preview, Program, an input, scopes · audio and so on) and a **Name** (leave empty for automatic).
4. Place the **Label** **On picture** (bottom left / bottom center) or **Below picture**. Automatic names are **With input name** (default) or just PREVIEW · PROGRAM.
5. **Tally borders (red = on air · green = preview)**.
6. **Send to monitor**: choose a connected monitor and use **Show this MultiView full screen on this monitor**. You can also choose this MultiView in the gear for Output 2–4, NDI and DeckLink outputs, recording, and display output.

Under heavy load, HongMix lowers the MultiView frame rate before it lowers Program.

### Scope and audio-meter cells

<img src="../../screenshots/2.9.0/cellpopup-en.png" width="520" alt="MultiView cell popup">

<img src="../../screenshots/2.8.7/01-multiview-scopes-meters-en.png" width="640" alt="MultiView scopes and meters">

In the cell popup, **Scopes · audio** turns a cell into a measuring instrument.

- **Waveform**, **RGB Parade**, **Vectorscope**, **Histogram**: pick Program, Preview or one input under **What the scope looks at**.
- **Audio meters (Master, buses, inputs)**: shows Master, the buses that are on, and every input with sound (yellow from −18 dBFS, red from −6 dBFS).
- **Audio meter on the right edge**: attaches a stereo meter to the right edge of input, Preview and Program cells (Program and Preview cells show Master and the Preview input).
- It goes out exactly as is to wherever this MultiView goes (monitor, Output 2–4, NDI, recording). Analysis runs at 10 Hz for up to 4 sources. If no cell uses it, nothing runs.
- When a **Test Signal** is in Program, the Program cell shows a red **⚠ TEST SIGNAL** warning.

<img src="../../screenshots/2.8.8/03-multiview-warning-en.png" width="640" alt="MultiView test signal warning">

> [!TIP]
> **Use it when — scope cells**
> If your camera shader has no scope hardware, set a cell next to the camera picture to a waveform and send it by NDI to the shader's seat so you can set exposure together. For the audio side, make another MultiView with audio-meter cells and send that.

## Scopes window

<img src="../../screenshots/2.9.0/scopes-window-en.png" width="640" alt="Scopes window">

**Scopes** on the bottom bar: view the waveform, RGB parade, vectorscope and histogram in a separate window. Open more windows with **+** to watch each camera separately. On the main window's Preview/Program you can turn on **Safe Areas** (90% action safe / 80% title safe / center mark).


## H Title Desk (3.0.0)

<p align="center"><img src="../../screenshots/3.0.0/d-title-desk-card-en.png" width="300" alt="H Title Desk card"> <img src="../../screenshots/3.0.0/d-title-desk-take-bar-en.png" width="560" alt="TAKE / OUT / NEXT"></p>

One window to run every title of the show: see all of them as thumbnails, fix the text, and put the next one on air with one key.

**Step by step**
1. Make title inputs first (**Add Input › Title**, or in the H Title Desk **New Title from Library…**). Each title input gets its own section on the desk ("5 · Lower third"); a new section takes the first free overlay.
2. Open it: **⋯ Tools › H Title Desk** on the bottom bar, or **Tools › H Title Desk** in the menu bar. It opens on the **Gallery**: every page as a thumbnail with its real text and page number. Red border = on Program, green = NEXT. Use **Search** (name, number, text), filters and the **Thumbnail size** slider.
3. Click a card: it becomes NEXT and the **Desk** opens with **PREVIEW (next)** over the Program picture and the card's fields. **A click never puts a card on air.** Only the **TAKE** button, **F1**, **Space**, or the **On/Off** key of an on/off section does. Type the text; typed text stays in the card and goes on air only with **TAKE**.
4. **TAKE** puts the NEXT card on air on its section's overlay. **OUT** takes that title out (press twice = cut at once). **All out**: **⇧Esc** (to leave on what was put up elsewhere, such as a logo: **⋯ › All Out: only titles the desk put up**). **NEXT ▶** moves to the next card.
5. Fix a typo on air: the edit waits instead of going live. The TAKE button turns into **Apply Changes (TAKE)** with an orange border. **TAKE** sends it again with the new text; **UPDATE** (**⌘↩**) changes only the text, with no out and in.
6. Jump to a page: type its number and press **↩**: that card becomes NEXT.
7. Undo: deleting, adding, duplicating or editing cards, and Import, can be undone with **⌘Z**, **Edit › Undo**, or the **Undo** button at the top (enabled only when there is something to undo).
- More pages: **Add page (with the current text)**. Data: **Link Data…** links the section to a Data Source (Window › Data Sources) and **Make a Card for Every Row**; arrows **← →** step rows.

**Bulk from Script (3.0.1)** — paste a list and get one card per line.
1. Click **Bulk from Script…** at the top of the H Title Desk (also in the ⋯ menu).
2. Paste the list: one person per line, columns split by a comma, tab, ` / ` or `|`.
   ```
   Jane Smith, Reporter
   John Doe, Commentator
   ```
3. Pick a design: an existing slot, or **New design (from the library)…**.
4. Match columns to fields — 1st column → `Name.Text`, 2nd → `Title.Text` (pre-filled for you).
5. **③ Make N cards** → one card per line. Made a mistake? **⌘Z**.
> **How this differs from a data link** — Bulk from Script **fills the cards once**. Editing the script afterwards doesn't change the cards. For content that **keeps changing during the show** (Google Sheets, CSV), use **Data link…** — the cards follow the source.

**Batch edit (3.0.1)** — **Batch edit…** at the top changes the **font · text color · bar (box) color** of every chosen title at once. Only the ticked items change, and **Undo these changes** puts everything back.

**Drop a file (3.0.1)** — drop a PSD, AI, Lottie, MOV, vMix GT or .htitle file on the desk gallery to get a new title slot with that design (after the report). The **Next** filter shows only the NEXT card.

**Keys while the H Title Desk is in front**: **F1** TAKE, **F2** OUT, **F3** NEXT (plus **Space** TAKE, **Esc** OUT, **↓ ↑** next/previous card, **← →** rows, number + **↩**, **⌘↩** UPDATE).

**Options and defaults**
- **F1 TAKE · F2 OUT · F3 NEXT**: on.
- **Click card to take** (⋯ menu): off. When on, a **lock** appears at the top. It starts locked every time the window opens (🔒 **Click = select**, safe); unlock it (🔓 **Click = TAKE**, red) and a click on a card puts it on air at once.
- Per card: hold timer (**until OUT** or a time after which it goes out by itself) and **Out on next cut**: off.
- Per section: overlay, **On/Off Buttons (scoreboard, logo)**, **AR follow (experimental)**.
- **Export… / Import…** saves the desk as a file. The desk is saved in the project only once you use it.
- API: `TitleDeskTake`, `TitleDeskOut`, `TitleDeskAllOut`, `TitleDeskNext`, `TitleDeskPrevious`, `TitleDeskSelect`, `TitleDeskNextRow`, `TitleDeskPreviousRow`, `TitleDeskToggle`, `TitleDeskUpdate`.

**Common mistakes**
- *Empty desk ("No title inputs").* Add a title input first (step 1).
- *Typed text doesn't go on air.* That's on purpose (no accidents). Press **Apply Changes (TAKE)**, or **UPDATE** (⌘↩).
- *Clicking a card doesn't put it on air.* A click only selects. Press **TAKE** (F1, Space). To take by click, turn on **Click card to take** and unlock the lock.
- *Deleted a card by mistake.* **⌘Z** or **Undo**.
- *F1–F3 do nothing.* The H Title Desk window must be in front, and the option must be on. On some keyboards press **fn** with F1–F3.
- *Two titles replace each other.* They share an overlay. Pick another overlay in one section.
- *"this card's data row is gone, not taken".* The Data Source changed; pick the row again.

> [!WARNING]
> **Experimental (AR follow in the H Title Desk) — not yet checked on real equipment. Please tell us how it works with a GitHub issue.**


## Import vMix GT titles (3.0.0, experimental)

<img src="../../screenshots/3.0.0/08-gt-import-en.png" width="640" alt="vMix GT import report">

Bring your own vMix GT title designs (`.gtzip`) into HongMix as a title template, so you don't have to rebuild a lower third by hand.

**Step by step**
1. Open the title gallery: **Add Input › Title**, or in the H Title Desk **New Title from Library…**.
2. Click **Import vMix GT… (experimental)** and pick a `.gtzip` file that you made yourself or are allowed to use. A bare `.gtxml` also works, without its images.
3. The import report opens: the original preview next to the **HongMix result**, and three lists: **Imported as is**, **Approximated**, **Left out**, with an estimated match for the still picture.
4. Give it a name and click **Import as my template**. It is saved in your templates and picked for the new title. **Cancel** throws it away.
5. Text fields keep their vMix names (for example `Name.Text`), so `SetText`, Companion buttons and Data Sources work with the same names.

**What comes over**
- Kept: images, text (several lines, wrapping, alignment, line spacing, weight, uppercase), rectangles and ellipses, colors, gradients (several stops), outlines, opacity, rotation, layer order. The 1920×1080 layout maps to the title's size.
- One in/out effect for the whole title.
- Per-element In and Out (effect, delay, length) and image sequences come in too (3.0.1).
- Not yet: ticker direction, masks. They are listed under **Left out**.

**How it works**
- HongMix has its own reader (no vMix or GT-Plus code): it opens the ZIP, reads `document.xml` (UTF-8 or UTF-16), and maps each element to a title layer. Unsafe files (odd paths, huge sizes, DOCTYPE) are refused.
- The new drawing features are only used by imported titles, so your existing titles look exactly the same.

**Common mistakes**
- *"Not a GT file, or damaged (not a ZIP)".* Pick the `.gtzip` file as vMix saved it; a renamed or broken file is refused.
- *Fonts look different.* The title uses the font only if it is installed on this Mac. Install it, or choose another in the H Title Editor.
- *Something moved or is missing.* Check **Approximated** and **Left out** in the report, then fix it in the H Title Editor.

> [!NOTE]
> vMix and GT Title Designer are names of StudioCoast; HongMix is not affiliated with them. Import only files you made yourself or have the right to use. HongMix does not include any vMix titles.

> [!WARNING]
> **Experimental — tested with our own sample files, not yet with many real vMix titles. Please tell us how it works with a GitHub issue (without attaching titles you may not share).**

## Build your own titles · import files (3.0.1)

<img src="../../screenshots/3.0.1/titles-editor-en.png" width="760" alt="Title editor — layers, align, timeline, preview playback">

Start from an empty screen, or bring in a design file or an After Effects render as is and turn it into a **title whose text you can edit**. Nothing here touches the on-air picture.

> **Use it when** — a designer hands you a lower third made in PSD, AI or After Effects, and you need to keep changing only the name and role.

**Start a new title**
1. In the title gallery (**Add Input › Title**), pick **Blank title**, the first tile, to start from an empty screen.
2. Click **Create from file…** next to it, or drop a file on the gallery, to make a new title from that file.
3. The import report lists what came in **as is**, what **changed** and what was **not imported**. Check it and add the title.

**Editor (Input Settings › Title editor)**
- **Layer list** (left): top = front. Drag to reorder, 👁 to hide, 🔒 to lock. ⌘-click to pick several.
- **Align and distribute**: aligns the picked fields left, center, right, top or bottom, and spaces 3 or more evenly. With one field picked it aligns to the screen (or **Align to safe area**).
- **Undo / Redo**: ⌘Z / ⇧⌘Z, 100 steps.
- **Add field**: text, shape, image, table, plus **Video (MOV · MP4 · PNG sequence)**, **After Effects (Lottie JSON)** and **Import from file (PNG · PSD · AI)**.
- **Drop on the preview**: drop a file on the preview to add it to the current title.
- **▶ Preview In / Preview Out** (Space): plays only inside the editor. The on-air picture is unchanged.
- **Timeline**: one bar per field. Drag a bar to set its start, drag its right end to set its length.
- **When Cut to Program**: what a title does when you cut it to Program as the whole picture. **Animate over Previous Picture** (default) plays the In animation over the picture before. Behind a title that leaves part of the picture free, such as a lower third, that picture and its sound stay. **Complete at Once** shows the finished title from the first frame. **Play In Animation** is the way up to 3.0.8 and starts from black. In all other cases the previous input's sound stops at the cut. Mix, Stinger and overlays always play the In animation.
- **Animation — (this field only)**: shows up when you pick a field. Set In and Out effects, delay, length and auto Out per field. Leave it empty and the field uses the title-wide setting, as before.
  - **Loop**: while on air — pulse, blink or float.
  - **When the data changes**: when the text changes (data or SetText) the old text goes out and the new text comes in (an effect, or **crossfade**).
- **In · Hold · Out bar**: on video and Lottie fields, drag the three parts to set where TAKE holds and where OUT continues.
- **Quick Edit / Design** (top left): **Quick Edit** shows only the text and pictures to change, large, with the design locked — for the operator during the show. **Design** has every tool.
- **Glow**: next to shadow and outline on text fields. Enter a color for a soft glow around the letters.

**Files you can import**
| File | What you get |
|---|---|
| PNG · JPG | A full-screen (16:9) image becomes the background; anything else is placed centered at its own size |
| PSD | One field per layer. **Text layers become editable text fields** (font, size, color, alignment); other layers become images. Hidden layers and groups and opacity are kept |
| AI · PDF | The artwork **stays vector** (sharp at any size), and the text inside it becomes one text field per line. The original text is taken out of the art so it **isn't drawn twice** (over 40 lines it stays, with a note). Hidden layers stay hidden |
| AI · PDF layers (experimental, off) | Turn on **Experimental: import PDF/AI layers separately** in the editor's **＋ Add** menu: layers saved with Illustrator's "Create Acrobat Layers" become one picture each |
| PSD 16/32-bit · CMYK | Imported as one flattened picture (save as 8-bit RGB for layers) |
| vMix GT (.gtzip · .gtxml) | Positions, text, shapes, images and per-element animation as they are (In / Out on a group reaches every element in it, 3.0.1). Missing fonts and what isn't supported yet are in the report |
| Lottie .lottie (dotLottie) | Unpacked; the first animation and its pictures are imported |
| MOGRT | The poster picture as background, text controls as text fields. The After Effects motion inside can't be drawn without AE — use the **H Title Exporter** |
| .htitle (H Title Exporter) | AE text as editable fields, the rest as alpha video, markers as hold and Out points |
| EPS | Macs can't read EPS since macOS 14 → save as PDF (or AI) in Illustrator |
| Lottie (After Effects → Bodymovin JSON) | Plays the motion as made. **AE text layers become editable fields** that work with `SetText` and data links. AE markers `TAKE`/`OUT` set the hold and Out points |
| MOV · MP4 · PNG sequence (with or without alpha) | A video layer. With alpha, HongMix finds when the graphic is fully in, when it starts going out and where the text goes, then **places name and role text on top automatically**, timed with the video |

**Using a lower third made in After Effects**
1. **Best — Lottie**: export JSON from AE with Bodymovin (LottieFiles). Keep the text as AE text layers and you can edit it in HongMix. Add composition markers `TAKE` (where to hold) and `OUT` (where Out starts) if you can.
2. **Rendered as video**: ProRes 4444 (alpha) MOV, MOV or MP4 without alpha, and PNG sequence folders all work. Render only the graphic without text and put the text on top as HongMix text fields. Then you never re-render to change a name.
3. **Easiest — H Title Exporter for After Effects**: get `H Title Exporter.jsx` with **Get the After Effects script…** (gallery, or the editor's ＋ menu) and give it to the designer. In their AE, once: **Settings › Scripting & Expressions › Allow Scripts to Write Files and Access Network**. Then **File › Scripts › Run Script File…** → tick the text layers to keep editable → save, and you get a `.htitle` folder. Composition markers `IN` (or `TAKE`) and `OUT` become the hold and Out points. Drop it on HongMix and you're done. **The playout Mac needs no AE.** Parent (Null) motion and the Graph Editor's ease curves come along, and Drop Shadow / Glow on text stay editable (text with other effects comes in as a picture).
4. A video field's **Hold (end of In)** and **Out starts** times set where TAKE holds and where OUT continues. With alpha, **Find hold and Out again from alpha** finds them for you.
5. **While on air** (3.0.1): **Play the motion between IN and OUT (like After Effects)** is the default for newly imported AE, Lottie and video titles. After TAKE it plays past the IN marker up to just before the OUT marker; if the title stays on longer, it stops on the frame just before OUT. Example: IN 1.2 s · OUT 4.0 s → the light sweep from 1.2 to 4.0 s runs, then it waits on the frame just before 4.0 s. Choose **Freeze on the IN frame** for the old behavior (titles saved before 3.0.1 keep it).

**Common mistakes**
- *The font looks different.* If the font isn't on this Mac a similar one is used and the report lists it under **Changed**. Install the font.
- *PSD effects look different.* Since 3.0.1, layer masks and clipping masks are applied to the pictures, and drop shadow, stroke and color / gradient overlay are drawn as in Photoshop (on text layers they become the editable field's shadow and outline). Glow, bevel, satin, pattern and adjustment layers are left out and listed in the report. Rasterize the effect if you need it.
- *I can't edit the Lottie text.* Text converted to shapes can't be edited; export it as text layers. A Lottie with no text at all can still get text on top with **Add field › Text**.

> [!NOTE]
> All of this is HongMix's own reading and drawing code (no new outside libraries). Imported files are copied into `title folder/Assets`, so moving the originals does not break the title.

## Replay MultiView layout (3.0.8)

MultiView has a new layout, **Replay: decks A·B large + CAM 1–4**. Replay decks and cameras can also be picked for cells of other layouts. In an older version, a project using this layout shows a different one (large cells on top).

---

[← 7. Audio mixer](07-audio-mixer.md) · [Contents](README.md) · [9. Outputs →](09-outputs.md)
