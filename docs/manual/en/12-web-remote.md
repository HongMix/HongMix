<sub>HongMix 3.0.2 Manual · [Contents](README.md)</sub>

# 12. Web remote and Web server

The web remote is the switcher moved into a browser. Use it from a laptop, iPad or phone on the same network. There are also **role-based phone pages** for moderators, Video Cue, the mixer, the teleprompter, the inbox and tally. All pages are gathered on one screen in **Settings › Web server**.

## Enable remote control

<img src="../../screenshots/2.9.0/remote-en.png" width="640" alt="Settings › Web server › Remote control">

Remote control is **off by default**. While it is off, ports 8088 and 8099 are not opened at all.

1. Open **Settings** (⌘,) › **Web server**. (The **Network** tab only has a note saying "Remote control, web links and ports are in Settings › Web server".)
2. Under **Remote Control (Web Remote · API 8088 · Companion 8099)**, turn on **Enable remote control**.
3. Choose **Allow**:
   - **Devices on the network (Companion · Stream Deck · phones)** — usually this one.
   - **Links only (Talent, Video Cue, Audio Mixer links, tally)** — only links with a key, and tally. The web remote and API are blocked from other devices.
   - **This Mac only** — won't open from phones or other computers.
4. Optional: **Only these IPs (comma-separated, empty = all)** and **Web/HTTP password (empty = none)**. If you set a password, the browser asks for it (any user name). Once a password is set, **With a password, TCP 8099 only from this Mac and the listed IPs** applies too (on by default). For Companion on another Mac, add that device's IP to the list. Setups that already used a password in an earlier version stay open, with a warning in Settings.

Changes apply immediately.

> [!WARNING]
> Without a password, you get a warning that anyone on the same network can switch the stream. On a network shared by many people, such as venue Wi-Fi, always set a password.

**Files from other devices (2.9.3)**: when another device names a file or folder (AddInput Video/Image/PDF/Photos, ListAdd, SetLUT, SetImage, VideoCueAdd, record backup / spill folder), it must be in **Movies, Pictures, Music, Desktop, Downloads** or on an **external disk** (/Volumes). Documents, Library, hidden folders and system folders are refused; stream inputs take only network addresses (rtmp, srt, rtsp, http…). On this Mac nothing changes. To allow every folder as before: `defaults write com.hongseunghoon.HongMix remoteAnyFilePath -bool true` (takes effect at once).

**Limits for other devices (2.9.4)**: another device can't store file, address or test functions in a schedule (ScheduleAdd) or a MIDI mapping (MIDILearn), because stored actions run with this Mac's rights. StreamingSetURL takes network addresses only, VideoCueListSave saves .hmcues files only, and the media inside a loaded cue list follow the same folder rule. Image cells of a data source added from another device use web pictures only. Time Machine backup disks are refused. A rundown item's actions run with this Mac's rights wherever NEXT was pressed. An HTTP request arriving on TCP 8099 closes the connection at once, and 5 wrong web/HTTP passwords in a minute from one device block that device for a minute.

**Web pages may connect (browser on this Mac, password required)**: off by default. Commands that another website sends through a browser are **always blocked**. When you turn this option on, a web page opened in a **browser on this Mac** (for example a webinar platform) is allowed to operate HongMix only when it sends the password in an `X-HongMix-Key` header. Browsers on other devices don't work, and after 5 wrong passwords it is blocked for a minute.

## Web server tab — every page on one screen

<img src="../../screenshots/2.8.5/01-webserver-en.png" width="640" alt="Settings › Web server">

The **Web features** list shows, for each page, the port, status, **Copy**, **New link**, and an on/off switch.

| Page | Port | For whom | Protection |
|---|---|---|---|
| **Web remote** | 8088 | Preview/Program, CUT and AUTO from a phone or iPad | Password (optional) |
| **HTTP API** | 8088 | HTTP API commands `/api/?Function=…` and the status XML | Password (optional) |
| **TCP API** | 8099 | Stream Deck and other control equipment (tools that connect over TCP) | IP restriction (with a password: this Mac and the listed IPs only) |
| **Moderator (Talent Cue)** | 8088 | The moderator sends messages and timers; full-screen button | Link key |
| **Video Cue remote** | 8088 | Cue GO/STOP and thumbnails from another device | Link key |
| **Audio Mixer remote** | 8088 | Faders and mute from a phone | Link key |
| **Teleprompter** | 8088 | Control page (connect with PIN). The view link is in the Teleprompter window | PIN |
| **Video Cue inbox** | 8088 | Others upload video files and add them to the cue list | Link key |
| **Tally** | 8088 | Red/green screen for camera operators, view only, no password | None (IP restriction applies) |
| **Telestrator** | 8088 | A presenter draws on clips from a tablet ([chapter 3](03-inputs.md#telestrator-308)) | Link key |
| **Backstage moderator link** | 8089 | Keeps the moderator link alive even if HongMix stops. Turn on or off in **Settings › General › Crash safety net** | Backstage |

- **Copy**: copies that page's exact address (with its key). Use this button rather than typing the address by hand.
- **New link**: makes a new key. The old link stops working (use it if a link leaks).
- **Check all**: opens each page on this Mac through its real link and shows **Working**, **Working · password**, **Off** or **Error**. It changes nothing.

> [!TIP]
> **Use it when — Check all**
> After arriving at a venue and changing networks, press it once before you send links to moderators and camera operators. If everything is green, just copy and send the links.

## Web remote

Address: the **Copy** button on **Web remote**, or `http://<Mac IP>:8088/`.

**Desktop layout (1100 px wide or more)**

<img src="../images/en-09-web-remote-desktop.png" width="640" alt="Web remote in a desktop browser">

- **PREVIEW** · middle column · **PROGRAM**. In the middle are **Quick Play**, **CUT**, 4 transition buttons with an effect **▾** and a time (ms), **OVERLAY 1–8**, **T-BAR** and **FTB**.
- A playback bar under **PROGRAM** (click to jump to that position).
- Input tiles: ⏮, ▶/❚❚, **Cut**, **Loop**, speaker, **1–8**.
- On the right, the **Audio Mixer / Title** panel, and below, **REC**, **STREAM** and **EXTERNAL** (always a confirmation when starting or stopping).
- Status at the top: **FPS**, **Render**, **Max**, **Drop**, and RTT and loss for each SRT input.
- **KO / EN** language switch, **?** help.
- **Quality** menu (remembered per device): **Smooth** (15 images per second, about 1–5 Mbps per picture), **Medium** (default, 8 images per second, about 0.6–1.5 Mbps), **Data saver** (2 images per second, about 0.2 Mbps). When the picture isn't visible, video sending stops, and even with several devices watching, HongMix encodes it only once.

**Title panel**: while you edit text, it does not go on air. It goes out only when you press **Apply**, and **Revert** cancels the changes. There is also preset stepping and IN / OUT.

**iPad portrait and small windows (700–1099 px)**

<img src="../images/en-10-web-remote-ipad.png" width="640" alt="Web remote on an iPad">

**Phone (under 700 px)**

<img src="../../screenshots/2.8.5/07-web-remote-phone-en.png" width="450" alt="Web remote on a phone">

A small PREVIEW | PROGRAM, a row of **CUT** · transition · **FTB**, and 2-column input tiles. Tabs at the bottom: **Switcher**, **Audio**, **Title**, **More** (overlays, the 4 transitions, T-Bar).

## Role-based phone pages

| Page | Picture | How to use it |
|---|---|---|
| Moderator (Talent Cue) | ![Moderator page](../../screenshots/2.8.5/03-web-talent-phone-ko.png) | Send messages, control the timer, and use **Full Screen** to make a tablet act as a stage monitor |
| Video Cue remote | ![Video Cue remote](../../screenshots/2.8.5/06-web-videocue-phone-ko.png) | GO / STOP / ◀ ▶ / PANIC, time remaining |
| Audio Mixer remote | — | Faders, M, S, buses |
| Teleprompter control | — | Enter the PIN, then start/pause and speed |
| Video Cue inbox | — | Upload files → added to the end of the Inbox list |

Treat link keys like passwords. Don't post them anywhere public, and don't reuse them as your general remote-control password.

## Camera tally

<img src="../images/en-12-tally.png" width="640" alt="Camera tally on a phone">

1. Copy the address with **Copy** on **Tally** and open it on the camera operator's phone (`http://<Mac IP>:8088/tally`).
2. Choose that camera's input.
3. If it is in Program, a red screen with **ON AIR**; if in Preview, a green screen with **PREVIEW**. It is already red while the input is coming in with a transition. Use **Change input** to pick another input.

Tally is view-only, so it opens without the HTTP password (the IP restriction still applies). It keeps the phone screen from sleeping; if a prompt appears, tap once. To also show red for inputs inside layers and MultiLayout boxes, turn on **Settings › General › On-Air Safety › One tally rule (inputs in layers and MultiLayout boxes light red too)**.

## Phone and web page features (2.9.0)

The web remote, tally and role pages gained the features below. The options are in **Settings › Web server**, and all are **off** by default (the old behavior).

<table>
<tr>
<td align="center"><img src="../../screenshots/2.9.0/web-remote-en.png" width="260" alt="Web remote"><br><sub>Web remote</sub></td>
<td align="center"><img src="../../screenshots/2.9.0/web-tally-en.png" width="260" alt="Tally"><br><sub>Tally</sub></td>
<td align="center"><img src="../../screenshots/2.9.0/web-camera-en.png" width="260" alt="Camera role"><br><sub>Camera role</sub></td>
<td align="center"><img src="../../screenshots/2.9.0/web-audio-en.png" width="260" alt="Audio role"><br><sub>Audio role</sub></td>
</tr>
</table>

### Two options (Settings › Web server)

| Option | When on |
|---|---|
| **Instant updates (push)** | The web remote and tally receive changes at once over one open connection. If it drops, the page notices within 3 seconds and goes back to the old way (asking periodically). Already open pages need a refresh |
| **Run risky buttons by press and hold** | REC · STREAM · EXTERNAL · FTB run only after a **1-second press and hold**, with no confirmation dialog. Let go before the ring fills to cancel. Off keeps the old confirmation dialog. Open pages follow within a few seconds |

### Tally page

- In Program the **screen flashes red with two vibrations**; in Preview it is **green with a short vibration**. The camera operator can turn this off on the phone with **Vibrate & flash** (vibration works only on devices that support it).
- **Screen wake lock** now applies to every phone page, so the screen doesn't go to sleep.

### Status badge

At the top of the page: the **latency in ms** (round trip to HongMix), the number of **other devices** controlling too, and **"Just changed on another device"** when another device changed something a moment ago.

### Add to Home Screen (opens like an app)

It opens with no address bar, so you can't wander off the page by accident.
- **Android (Chrome):** open the page, then ⋮ menu › **Add to Home screen**.
- **iPhone (Safari):** Share button › **Add to Home Screen**.

### Role pages

Add `?role=` to the address and the page opens straight in that role. The device remembers the last role. You can also change **Role of this device** from **Role · Help** at the top.

| Address | Role | What you see |
|---|---|---|
| `http://<Mac address>:8088/?role=camera` | **Camera (tally)** | A big tally for camera operators |
| `http://<Mac address>:8088/?role=audio` | **Audio** | Only the audio mixer |
| `http://<Mac address>:8088/` or `?role=director` | Director (default) | The full remote |

> [!WARNING]
> The web remote still follows the HTTP password and the **Allow** setting. Set a password on shared venue Wi-Fi.

## Phone intercom (3.0.7)

<img src="../../screenshots/3.0.7/intercom-mac-en.png" width="480" alt="HongMix Intercom window">
<img src="../../screenshots/3.0.7/intercom-phone-en.png" width="480" alt="Phone screens of the director and a camera operator">

Camera operators and other directors talk to the director and see their tally on **their own phones**. There is no app to install: they open a link or a QR code. Intercom sound never goes into Program, recordings or streams.

**Prepare (once)**
1. Open **Tools › Intercom › Prepare Numbers, Tally, Sound**. Plug earphones or a headset into the Mac.
2. **Numbers & Roles**: **Add Number** or **Make from Inputs**. Cameras are ticked for you; tick graphics or Replay only if you want them.
3. **Tally**: choose for each number where its on-air signal comes from: **HongMix, ATEM, TSL** or **Number only**. You can mix them.
   - **TSL** keeps the last color it received, because many switchers send only when something changes. To see whether a cable came out, look at **Last signal 2 min ago** in the setup and the Intercom window. If your switcher repeats its signal all the time, you can switch on **Show unknown when the signal stops for 30 s** in **TSL Setup**. Leave it off for a switcher that sends only changes: its tally would turn unknown on air.
4. **Sound and Video**: choose this Mac's microphone, where you listen, and the picture for phones.
   - On an audio interface, choose the **Channel** too: one input or output, or a pair such as 3/4.
   - Instead of a microphone you can choose **Master** or a **bus** of the Audio Mixer, for example to speak through a mixer channel with its own sound processing. Phones hear it only while you hold a talk key.
   - **Program sound on phones**: choose Master or a bus. Each phone turns it on and sets its volume.

**Start and invite**
1. Press **Start Intercom**. Before that it uses no network and no CPU.
2. When **Link ready** appears, use the link and QR code. They open HongMix’s phone page, so there is nothing to wait for. HongMix makes a temporary address only when that page does not open. That can take a few minutes; the window counts them. Your show is not affected.
3. Send a link or show the QR code.

| Link | For whom |
|---|---|
| All Cameras | One link for everyone. They tap their own number on the phone. Nobody can become director with it |
| Director | Only for directors. They see every tally and talk to one person or everyone |
| One Number | Goes straight to the number you chose |

4. On the phone: **Start → allow the microphone → number → sound test → enter**. Tablets and computers work too.

- Links keep working after you quit and reopen HongMix. **Make all links new when your crew changes.** Only links made with a temporary address end when HongMix quits. Phones already in go on even if the address is gone.
- Anyone with a link can come in. Sent it to the wrong person? **New link**: the old one no longer lets anyone in, but its holder can still knock. To stop that too, change all of them: **Address and all links › Make All Links New**.
- To remove a phone, right-click its number in the Intercom window and choose **Hang Up This Phone**. That browser stays out until you allow it again. Whoever has the link can come back with another browser: to be sure, choose **Hang Up and Make a New Link**.
- The phone page is an empty page, the same for everyone. The room and its secret keys never go to that page’s server.
- If you host the phone page yourself (`intercom-phone.html` on an https address), enter its full address under **Address and all links**. It is used exactly as entered: **Make All Links New** renews the links but cannot change that address. Leave the field empty for the temporary address.

**Talk and call**

| Button | What it does |
|---|---|
| Talk (right) | Hold: only while held. Tap: stays on |
| Listen (left), volume | Turns that number's sound off and on, sets how loud it is |
| Call (bell) | Plays a tone on their phone (vibration where the phone supports it) |
| Answer (shown only when someone calls) | Opens talk to the person who called |
| Talk to everyone / Call everyone | Everybody who is connected |
| Mute my microphone / Mute all sound | Everything at once |

- Closing the window keeps the phones connected and ends only the talk keys left on.
- An ATEM is only read, never controlled. When the signal is lost, phones show **tally unknown**.
- When a phone leaves Wi-Fi for LTE it reconnects by itself. Meanwhile it shows an orange **DISCONNECTED**, and a talk key that was left on comes back off.
- **Connect directly to phones on other networks** (Intercom window › **Address and all links**, on by default): a phone on LTE reaches this Mac without a relay server, with much less delay. HongMix opens a way in the router for a while and closes it when the phone leaves. It may not work when UPnP is off in the router, or on a hotspot or VPN. HongMix then picks the fastest of the free relay servers by itself, and picks again when the Mac's network changes. A relay is slower than a direct connection.
- Phones also show Program. Under **Sound and Video** choose who sees it (directors, everyone, off), the quality, and the data per phone. **Auto** lowers size and data together when the internet is slow. The picture is a little behind the show.
- Choose the microphone and where you listen in **Sound settings** at the top. The device remembers it as long as the link's address stays the same. The listening choice appears only in browsers that offer it.
- When you are done, **Sound settings › Leave and forget this device** removes your name and settings.
- **Direct** / **Relayed** and the ms next to a person show the path of the sound and the round trip.

**Keys on a computer** (devices with a mouse or trackpad)

| Key | What it does |
|---|---|
| Space | Talk to the chosen person while held |
| Digits | Director: choose that number (for 12 press 1, then 2) |
| 0 | Choose everyone |
| Esc | Stop all talk |

While you type in a text field, these keys never open talk. A held talk key ends when you switch to another window; one you tapped to stay on stays on.

> [!IMPORTANT]
> When a phone's screen turns off, the phone may stop its microphone and sound. Keep the screen on during the show, and test talking with every phone before it.

For Stream Deck, see [chapter 13](13-external-control.md#intercom-and-recording-pause-buttons-307).

---

[← 11. On-air safety](11-on-air-safety.md) · [Contents](README.md) · [13. External control →](13-external-control.md)
