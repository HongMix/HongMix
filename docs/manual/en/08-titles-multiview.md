<sub>HongMix 2.9.1 Manual · [Contents](README.md)</sub>

# 8. Titles and MultiView

## Adding a title

1. Choose **Add Input › Title**.
2. Pick a template from the gallery (lower third, full screen, LIVE/social/logo, countdown, clock, scoreboard, ticker and more). Designs you made yourself are marked ★.
3. After **OK**, put it on an overlay with **1–8** on the tile.

## Editing text and design

1. In the input's ⚙ menu, choose **Edit Title…**.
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

In **Window › Data Sources**, read Excel, CSV, JSON, XML/RSS, text and Google Sheets and link them to title fields. When the data changes, the titles change with it.

### Add a source

1. Under **New Data Source**, enter a **Name** and a Google Sheets link, a URL, or a file path (or **Choose File…**), then click **Add**.
2. Select the source on the left and check its settings:

| Setting | What it does |
|---|---|
| **Format** | **Auto**, **CSV / TSV**, **Excel (.xlsx)**, **JSON**, **XML / RSS**, **Text (one line = one row)** |
| **Sheet / path** | Excel: sheet name or number (empty = first sheet). JSON: the keys down to the array (for example `data.items`). XML: the repeating element (for example `item`). Empty = automatic |
| **Refresh interval** | How often the source is read again (1–3600 s). **Refresh Now** reads it at once |
| **First row is a header** | The first row gives the column names (CSV, Excel, text, JSON tables) |
| **Rows ↔ columns** | For sheets laid out as "name \| value" lines: the first column becomes the column names |

- A Google Sheet is only readable if it is shared as **Anyone with the link**.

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

### Step through rows during the show

- **Previous Row** / **Next Row** move the selected row; the window shows **Selected row: n / N**.
- **Auto next row** steps on its own every **Gap** seconds (1–600). **Loop** goes back to the first row after the last one (off: stops on the last row).
- API (vMix compatible, Value = the source name): `DataSourceNextRow`, `DataSourcePreviousRow`, `DataSourceSelectRow` (Value=Name,,Row, counted from 0), `DataSourceAutoNextOn` / `Off` / `OnOff`. HongMix adds `DataSourceLoopOn` / `Off` / `OnOff` and `DataSourceTransposeOn` / `Off`.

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

---

[← 7. Audio mixer](07-audio-mixer.md) · [Contents](README.md) · [9. Outputs →](09-outputs.md)
