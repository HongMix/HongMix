<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 14. HyperDeck and Videohub

HongMix controls any number of Blackmagic HyperDecks (recorder/players) and Videohubs (routers), as long as each has a different IP. Both features are **off by default**.

## Turning them on and adding devices

<img src="../../screenshots/2.9.0/blackmagic-en.png" width="640" alt="Settings › Blackmagic">

1. Open **Settings › Blackmagic**. (It is the same switch as **Blackmagic HyperDeck** / **Blackmagic Videohub** in **Settings › General › Extra features**.)
2. Turn on **Use HyperDecks** / **Use Videohub routers**.
3. Click **Add HyperDeck** / **Add Videohub** and enter a **Name** and the **IP address** (the device's IP). HyperDeck uses port 9993 and Videohub uses 9990.
4. Check that the status becomes **Connected**. Turning off a device's switch stops connecting but keeps it in the list. **Remove from the list** (the first device can't be removed).
5. **Record all** / **Stop all**: record or stop every connected HyperDeck at once (`HyperDeckRecordAll` / `HyperDeckStopAll`).

## HyperDeck

<img src="../../screenshots/2.9.0/hyperdeck-en.png" width="640" alt="HyperDeck window">

**Window › HyperDeck** (Tools › HyperDeck if the Tools menu is on).

1. Pick a device tab, and under **HongMix input** choose the input that receives that HyperDeck's picture (a capture card, DeckLink input and so on).
2. Click a clip in the list to **cue** it (play it from Program or with ▶).
3. **When the connected input goes to Program, the HyperDeck plays.** **When it leaves Program**, choose **Play**, **Stop**, or **Stop, back to the clip start**.
4. Previous clip / next clip, record / stop recording, clip length and time remaining.

A deck that is recording keeps recording when its input leaves Program. (3.0.2)

<img src="../../screenshots/2.8.6/04-hyperdecktile-en.png" width="504" alt="HyperDeck input tile">

Under the connected input tile appear the deck name, current clip, time remaining and the **● Record / ⏮ / ▶⏸ / ⏭** buttons. The name you set shows on tiles, tally, MultiView and the web remote.

> [!TIP]
> **Use it when** you run the broadcaster's way, rolling a VCR stored on a HyperDeck with one cut on the switcher. Put the input in Program and the deck plays by itself; take it out and it stops.

## Videohub

<img src="../../screenshots/2.9.0/videohub-en.png" width="640" alt="Videohub window">

**Window › Videohub** (Tools › Videohub if the Tools menu is on). Shows the names, connections and locks of Videohubs on the same network in real time.

1. Choose a unit from the tabs at the top.
2. **Panel** view: pick a **Destination (output)**, then **Click = route this source** on a source tile. **Undo** puts the last route back to the previous source.
3. **Matrix** view: connect directly in the output × input grid.
4. **Arrange**: make groups, drag tiles, hide them (no routing happens while arranging). Find names with **Search**.
5. Rename: right-click a tile › **Rename…**. Press Enter to save and it shows on every Videohub panel.

- A destination locked by another panel shows **Locked by another panel** and can't be changed.
- If the connection drops, it reconnects automatically with "Connection lost — reconnecting…".
- API: `VideohubRoute` (Value=output,input), choose a unit with `Device=`.

> [!NOTE]
> HyperDeck and Videohub were tested with simulated devices. Reports from real hardware are welcome. This feature came in as a community contribution (from otiumvisuals).

---

[← 13. External control](13-external-control.md) · [Contents](README.md) · [15. Settings tabs →](15-settings.md)
