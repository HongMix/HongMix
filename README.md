<p align="center">
  <img src="Resources/AppIcon.png" width="140" alt="HongMix icon">
</p>

<h1 align="center">HongMix</h1>

<!-- HongMix 2.5.1 was updated at Vancouver International Airport (YVR). -->

<p align="center">
  <b>A free live production switcher for the Mac. One MacBook (Apple Silicon) is the whole control room.</b><br>
  Pro switcher layout · HTTP / TCP control API · SRT · RTMP · NDI® · DeckLink · English / 한국어 / Nederlands / Français / Español / Polski / हिन्दी
</p>

<p align="center">
  🎉 <b>Happy New Year 2027!</b> 새해 복 많이 받으세요
</p>

<p align="center">
  <a href="https://github.com/HongMix/HongMix/releases/latest"><b>⬇️ Download the latest release</b></a>
  &nbsp;·&nbsp; <a href="docs/manual/en/README.md">Manual</a>
  &nbsp;·&nbsp; <a href="CHANGELOG.md">Changelog</a>
  &nbsp;·&nbsp; <a href="https://github.com/HongMix/HongMix/issues">Feedback</a>
  &nbsp;·&nbsp; <a href="#wanted">🎁 Gear wanted</a>
  &nbsp;·&nbsp; <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <a href="https://github.com/HongMix/HongMix/releases/download/v3.0.8/HongMix-intro.mp4"><img src="docs/screenshots/3.0.8/intro.gif" width="720" alt="HongMix in 13 seconds: switching, MultiView, scoreboard, Replay, Mac Link and Telestrator"></a><br>
  <a href="https://github.com/HongMix/HongMix/releases/download/v3.0.8/HongMix-intro.mp4"><b>▶️ Watch the intro video (94 s, with sound)</b></a>
</p>

> [!NOTE]
> **HongMix 3.0.9 (2027-01-02)**: **cut to a full-screen title without black frames**, and work **the main Mac's plugins from the sub Mac**. [What's new](CHANGELOG.md)
>
> **HongMix 3.0.8 (2027-01-01)**: **Mac Link** (join two Macs with a PIN and share out Replay, audio and the prompter), **Clip Studio** (make clips while you record) and **Telestrator** (draw on the picture from a tablet). [What's new](CHANGELOG.md)
>
> **HongMix 3.0.7 (2026-12-31)**: an **intercom on phones** (talk, call, tally and the Program picture through a link, no app), **recording pause**, **OMT output**, **Status Light** and **Show Lock**, and four new demo shows. [What's new](CHANGELOG.md)
>
> **HongMix 3.0.6 (2026-12-29)**: RTMP and SRT streams use the whole bitrate you set, and on a slow line VBR streams lower their quality instead of skipping pictures. SRT inputs no longer repeat a picture now and then, and uneven USB camera pictures are shown in order (not yet measured with a real camera). [What's new](CHANGELOG.md)
>
> **HongMix 3.0.5 (2026-12-27)**: fixes for stability, titles and sound. USB cameras no longer stay black, a slow disk no longer costs pictures, and network sources play in sync. Streams and recordings with the same settings are encoded once. DeckLink and UltraStudio support, missing from the 3.0.1 to 3.0.4 downloads, is back (**not tested with real hardware yet**). [What changed](CHANGELOG.md)
>
> **HongMix 3.0.4 (2026-12-25), hotfix**: **Update Now** installs new versions from inside HongMix, and the Pre-show Check no longer says "up to date" from an old check. Install 3.0.4 by hand once; later versions can update from inside.
>
> **HongMix 3.0.3 (2026-12-25)**: a new Replay window, a sound choice for every camera, editable IN / OUT on saved clips, tools pinned to the bottom bar, Web Browser input and security fixes.
>
> **🆕 HongMix 3.0.2 is out (2026-12-24)**: **Delay in Replay** (channels A and B can each go out seconds, minutes or hours late), **Encoding Test** (how much video this Mac can encode, and a question before it is too much), **closed captions (CEA-608)**, **Virtual PTZ in PTZ Control**, and fixes for lost, repeated and skipped frames. [What's new](CHANGELOG.md)
>
> **Before you update:** recordings can be up to about 1.4 times larger, Replay keeps 30 GB free on its disk, and Companion on the same Mac needs module 0.7.0.
>
> **Download:** [PKG installer (recommended)](https://github.com/HongMix/HongMix/releases/download/v3.0.9/HongMix-3.0.9.pkg) · [DMG](https://github.com/HongMix/HongMix/releases/download/v3.0.9/HongMix-3.0.9.dmg) · [SHA256](https://github.com/HongMix/HongMix/releases/download/v3.0.9/SHA256SUMS.txt) · [Companion module](https://github.com/HongMix/HongMix/releases/download/v3.0.9/hongmix-switcher-0.9.1.tgz)

## 3.0.9: title cuts without black

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.9/title-cut-en.png" width="420" alt="When Cut to Program"><br><b>When Cut to Program</b><br>A full-screen title cut to Program showed 2 to 4 black frames first. Now there are none, with nothing to set, and each title can choose its way.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.9/plugin-en.png" width="420" alt="Plugin settings on the sub Mac"><br><b>The main Mac's plugins on the sub Mac</b><br>Open plugin settings, the Plugin Manager and the Audio Matrix from the sub Mac's Audio Mixer.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.9/clip-en.png" width="420" alt="Clip Studio on the sub Mac"><br><b>Clips from the sub Mac</b><br>The main Mac's running recording opens by itself, and your items go to its Video Cue.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.9/intercom-sound-en.png" width="420" alt="Intercom sound and video"><br><b>Choose the intercom's sound</b><br>Channels of an audio interface, the bus you speak through, and the bus phones hear.</td>
  </tr>
</table>

Clip Studio on the sub Mac and the intercom choices were made by [@otiumvisuals](https://github.com/otiumvisuals) (Niels). Thank you!

[Titles](docs/manual/en/08-titles-multiview.md) · [Mac Link](docs/manual/en/22-mac-link.md) · [What changed in 3.0.9](CHANGELOG.md)

## 3.0.8: share the show between two Macs

### Mac Link

Join two Macs running HongMix with a **PIN**. The main Mac does the switching while a second operator runs Replay, the audio mixer, the teleprompter, talent messages and Video Cue on the sub Mac. The windows are the ones you already know.

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.8/maclink-main-en.png" width="420" alt="Main Mac"><br><b>Main Mac</b><br>Choose <b>This Mac Is Main</b> in <b>⋯ Tools › Mac Link…</b> to get a PIN.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.8/maclink-sub-en.png" width="420" alt="Sub Mac"><br><b>Sub Mac</b><br>Enter the PIN, then choose for each window whether it controls <b>This Mac</b> or the <b>main Mac</b>.</td>
  </tr>
</table>

1. Open the same version of HongMix on both Macs, on the same network. Wired is best.
2. Choose **This Mac Is Main** on one Mac and **This Mac Is Sub** on the other.
3. Enter the PIN on the sub Mac. From then on they connect by themselves.

<p align="center"><img src="docs/screenshots/3.0.8/replay-sub-en.png" width="100%" alt="The Replay window on the sub Mac"></p>

<p align="center"><img src="docs/screenshots/3.0.8/videocue-sub-en.png" width="100%" alt="Video Cue on the sub Mac"></p>

- Cuts, streams and recordings stay **on each Mac**.
- If the link drops, the window says so at once. Buttons pressed while it is down are not saved up and run later.
- For Replay, choose which Mac records. Clips made on the sub Mac are copied into the main Mac's clip list.

### Clip Studio

<p align="center"><img src="docs/screenshots/3.0.8/clipstudio-en.png" width="100%" alt="Clip Studio"></p>

Scrub back through the recording while it keeps running, drop markers and export clips right away. Vertical 9:16 clips and markers for your editing app work too.

### Telestrator

<p align="center"><img src="docs/screenshots/3.0.8/telestrator-en.png" width="100%" alt="Telestrator"></p>

A commentator plays a moment on a tablet and draws on it, live on air. Open **Window › Telestrator** and scan the QR code to start.

### How much we tested

Recording, a 3-minute delay, three Replay cameras, four streams, two intercom phones and Mac Link ran **all at once for 2 hours**.

| In 2 hours | Result |
|---|---|
| Pictures lost on Program, in the recording and in the delay | **0** |
| 12,232 commands from the sub side | **0 failed** (slowest answer 0.1 s) |
| Mac Link cut on purpose 22 times | **Reconnected every time** |

Measured on one M1 Max MacBook Pro with two copies of HongMix linked. Over the network we also checked NDI and OMT with a macOS virtual machine. We have not tested two physical Macs yet, so please rehearse before a show.

Clip Studio, Telestrator, the Video Cue additions and the pairing idea behind Mac Link came from [@otiumvisuals](https://github.com/otiumvisuals) (Niels). Thank you.

[Mac Link](docs/manual/en/22-mac-link.md) · [Clip Studio](docs/manual/en/10-replay-captions.md) · [Telestrator](docs/manual/en/03-inputs.md) · [What changed in 3.0.8](CHANGELOG.md)

## 3.0.7: an intercom on phones, and a calmer show

### Intercom on Phones

Your camera operators' phones become the intercom. They join with a link or QR code, **no app to install**, then talk with the director, call, and see the tally for their number and the Program picture.

<p align="center"><img src="docs/screenshots/3.0.7/intercom-steps-en.png" width="100%" alt="Open the link, pick a number, then the camera operator and director screens"></p>

<table>
  <tr>
    <td width="25%" align="center">① Open the link, press Start</td>
    <td width="25%" align="center">② Pick your number</td>
    <td width="25%" align="center">③ Camera: tally and talk</td>
    <td width="25%" align="center">④ Director: talk to everyone</td>
  </tr>
</table>

1. Make numbers in **Tools › Intercom** and press **Start Intercom**.
2. Send the **All Cameras** link to the crew, and the **Director** link to the director only.
3. On the phone, press **Start** and pick a number. Now you can talk.

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-mac-en.png" width="420" alt="Intercom window on the Mac"><br><b>Intercom window on the Mac</b><br>Listen, volume, call and talk for every number. Companion buttons too.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-director-en.png" width="420" alt="Director screen (tablet)"><br><b>Director screen (tablet)</b><br>Watch the program, talk to any number and answer calls.</td>
  </tr>
</table>

**Set it up on the Mac in four steps.**

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-setup-numbers-en.png" width="420" alt="① Numbers and roles"><br><b>① Numbers and roles</b><br>Give every number a role and a name, or make them all from your inputs.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-setup-tally-en.png" width="420" alt="② Tally"><br><b>② Tally</b><br>Pick HongMix, ATEM or TSL for each number and mix them freely. ATEM and TSL were tested with simulated gear only.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-setup-sound-en.png" width="420" alt="③ Sound and video"><br><b>③ Sound and video</b><br>Choose the microphone, the earphones and the picture quality for phones. Intercom sound never goes into the program or recordings.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/intercom-invite-en.png" width="420" alt="④ Start and invite"><br><b>④ Start and invite</b><br>Scan the QR code or send the link. The code in this picture is only an example and opens HongMix on GitHub.</td>
  </tr>
</table>

**Works over LTE and 5G too.** Phones on other networks try a direct connection first and use a free relay if that fails. Sound can then be 1 to 2 seconds late.

<p align="center"><img src="docs/screenshots/3.0.7/intercom-direct-en.png" width="100%" alt="Connect directly to phones on other networks"></p>

> Needs the internet and uses free public services (GitHub Pages, VDO.Ninja, Cloudflare). We do not run them, so we cannot promise they are always available. Test every phone before the show.

### Keeps your show safe

<p align="center"><img src="docs/screenshots/3.0.7/status-en.png" width="100%" alt="Status Light"></p>

**Status Light:** One light in the top bar watches streams, recordings, sound, inputs and the Mac, and says what to do.

<p align="center"><img src="docs/screenshots/3.0.7/lock-en.png" width="100%" alt="Show Lock"></p>

**Show Lock:** While it is on, risky buttons such as stopping a recording or stream need a 2-second hold. Cuts and titles work as usual.

### Recording and output

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/recpause-en.png" width="420" alt="Recording pause"><br><b>Recording pause</b><br>Leave out the break and keep one file. <b>REC › Pause</b>, then <b>Resume</b>.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.7/omt-en.png" width="300" alt="OMT output"><br><b>OMT output</b><br><b>Add External Output › OMT</b>. Install the OMT library once first.</td>
  </tr>
</table>

### Steadier recording and Replay

We ran recording, Replay, a one-hour delay, 4 streams and 2 intercom phones **all at once for 2 hours**.

| In 2 hours | Pictures lost |
|---|---|
| Program and the recording | **0** |
| 3 Replay cameras (ProRes) | **0** |
| One-hour delay | **0** |

- Program no longer skips a few pictures at the moment Replay recording starts.
- The very last bit of sound now stays in the recording.
- After a crash, HongMix starts your recording and stream again if you turned that setting on (checked with a recording, not yet with a stream). Found and fixed by @otiumvisuals.

Measured on one M1 Max MacBook Pro with a build almost the same as the final one. The final build ran the same set-up for 30 minutes (with a 2-minute delay) and also lost 0.

### Demo shows to try right away

<p align="center"><img src="docs/screenshots/3.0.7/demo-shows-en.png" width="100%" alt="Demo shows to try right away"></p>

Pick **News, Talk Show, Sports or Concert** in **Help › Try a Demo Project…** and start switching.

[Intercom](docs/manual/en/12-web-remote.md) · [Recording and OMT](docs/manual/en/09-outputs.md) · [On-air safety](docs/manual/en/11-on-air-safety.md) · [What changed in 3.0.7](CHANGELOG.md)

<a id="wanted"></a>

## 🎁 Wanted: Blackmagic gear (Korea, any condition)

HongMix is built by one person in Korea. It has DeckLink code. **It does not have a DeckLink.** 😅

| Wanted | How things stand | What I would do with it |
|---|---|---|
| **DeckLink** | All code, no card. Like owning sheet music but no piano | Test input, output, 1080i and Fill & Key |
| **UltraStudio** | I know the name by heart | Plug it into a MacBook and leave it on all day |
| **SDI and HDMI capture cards** | I hear each one has its own personality | Get to know them one by one |
| **ATEM switcher** | Tested with a pretend ATEM. Pretend ATEMs are always polite | Get tally from a real one |
| **HyperDeck** | So far I only talk to a simulator | Light up a real REC button |

- **Condition:** dust welcome, scratches welcome. It only has to power on.
- **Payment:** late-night testing, fixed bugs and a thank-you in the changelog.
- **Contact:** write "I have one in a drawer" in [Issues](https://github.com/HongMix/HongMix/issues). Please leave out addresses and phone numbers, because everyone can read them.

Only half serious, so no pressure. The best gift is trying HongMix with gear you already own and **[telling me how it went](https://github.com/HongMix/HongMix/issues/159)**. "It did not work" is welcome news too.

## 3.0.4: update with one button

<p align="center"><img src="docs/screenshots/3.0.4/update-en.png" width="760" alt="Update Now, downloading, ready to install, updated"></p>

1. Open the **Pre-show Check** and press **Update Now** at the top. You can keep working while it downloads.
2. Press **Install and Restart** when you are ready. HongMix opens again with your project.
3. If something is wrong, press **Go Back**. If the new version does not start, the previous one comes back by itself.

Nothing is downloaded or installed while recording, streaming or recording Replay.

[Manual](docs/manual/en/11-on-air-safety.md) · [What changed in 3.0.4](CHANGELOG.md)

## 3.0.3: the Replay window

<p align="center"><img src="docs/screenshots/3.0.3/replay-en.png" width="860" alt="The Replay window in 3.0.3"></p>

1. **Choose the sources**: pick an input under each camera picture (**Picture**). Click a picture (or press 1–4) to switch the angle of the selected deck.
2. **Choose the sound**: **Sound** is what gets recorded with that camera. Leave it as it is to record the camera's own sound. A change applies to what is recorded from then on.
3. **Make a clip**: press **Record**, then **SET IN** and **SET OUT**, or **QUICK 5s / 10s / 20s**. Play it with **A** / **B**.
4. **Edit IN and OUT**: double-click a clip's IN or OUT time, type a time or seconds such as +2 or -1.5, and press **Apply**.

<table>
  <tr>
    <td width="33%" valign="top"><img src="docs/screenshots/3.0.3/camera-sound-en.png" width="280" alt="Choose the sound under each camera"><br><b>Choose the sound under each camera</b></td>
    <td width="33%" valign="top"><img src="docs/screenshots/3.0.3/clip-edit-en.png" width="280" alt="Edit a clip's IN and OUT"><br><b>Edit a clip's IN and OUT</b></td>
    <td width="33%" valign="top"><img src="docs/screenshots/3.0.3/pin-tools-en.png" width="280" alt="Pin tools to the bottom bar"><br><b>Pin tools to the bottom bar</b></td>
  </tr>
</table>

[Replay manual](docs/manual/en/10-replay-captions.md) · [What changed in 3.0.3](CHANGELOG.md)

## New in 3.0.2

> **A note from the maker**
>
> The media encoding structure in 3.0.2 gave me a hard time. I have been working through the night for three days now, in the Bahamas, Canada and Korea. Honestly, parts of it were tough, but I am checking everything through to the end so that you can rely on it for live production.
>
> Delay in Replay exists thanks to Doug of PokerGO, a colleague and a really close friend of mine. Sending the picture out a set time later was Doug's idea. Thank you, Doug.
>
> I am doing my best to reply to your pull requests and feedback. If an answer takes a while, thank you for your patience. To everyone who has shared such good ideas, and so kindly: thank you, sincerely.
>
> — Seunghoon Hong

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/delay-deck-en.png" width="420" alt="Replay channel A in Delay mode"><br><b>Delay in Replay</b><br>Switch a Replay channel (A / B) from <b>Replay</b> to <b>Delay</b>, and it plays the Replay recording seconds, minutes or hours behind live, through the same Replay A / B inputs. Each channel has its own delay, <b>Hold</b>, <b>−10 s</b> / <b>+10 s</b>, <b>LIVE</b> (asks first when on air) and <b>Lock</b>. Until the delay has filled, the picture is black and silent, so start Replay recording early. Idea: Doug (PokerGO). <a href="docs/manual/en/10-replay-captions.md#delay-302">How to use it</a></td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/delay-monitor-en.png" width="420" alt="Monitor tab with both channels"><br><b>Monitor tab and one-click angles</b><br>The <b>Monitor</b> tab shows both channels at a glance, and <b>Apply the same delay to both</b> sets them together. Every channel has its own <b>CAM 1–4</b> buttons under its picture, with the source name: one click switches that channel, in Replay and in Delay mode. The [A] / [B] buttons and keys 1–4 work as before.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/encoding-test-en.png" width="420" alt="Encoding Test"><br><b>Encoding Test: know the limit before the show</b><br>Measures in about 40 seconds how much video your Mac can encode, then shows what your streams, recordings and Replay cameras would use. If a click would go past 100%, HongMix asks first: <b>Cancel</b>, <b>Start Anyway</b> or, when it helps, <b>Use HEVC</b>. Open it from <b>Pre-show Check…</b>. <a href="docs/manual/en/09-outputs.md#encoding-test-and-load-warning-302">Details</a></td>
    <td width="50%" valign="top"><b>You see it when something is lost</b><br><b>Frames lost</b> in the top bar names the output and what to do. <b>REC STOPPED</b> appears when a recording, MultiCorder or Replay should be recording and isn't, with <b>Record to Another Folder</b>. Only on your screen, never on Program. <a href="docs/manual/en/11-on-air-safety.md#frames-lost-and-recording-stopped-notices-302">Details</a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/cc-record-en.png" width="420" alt="Edit Output, Closed Captions section on a recording"><br><b>Closed captions (CC) in your stream and recordings</b><br>Turn on <b>Embed closed captions (CC)</b> for an output, and the finished lines of Live Captions go into the H.264 video as CEA-608, which viewers turn on with the player's CC button. RTMP / SRT streams and MOV / MP4 / TS recordings, original or translation, with or without captions on Program. Off by default. Requested by basvcds (#143).</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/cc-korean-warning-en.png" width="420" alt="Warning: Korean can't be sent as CEA-608"><br><b>Tells you when a language can't go out</b><br>CEA-608 carries English and Western European letters only. For Korean, Japanese, Chinese or Cyrillic speech the output says so and suggests sending the translation instead.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/macro-panel-en.png" width="420" alt="Macro Panel"><br><b>Macro Panel: your own buttons</b><br>A page of buttons you make yourself, like a Stream Deck inside HongMix. One button runs several actions, lights up with the tally and shows live values. REC and STREAM stop only when you hold. Built by <b>@otiumvisuals</b> (#158).</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/browser-nav-en.png" width="420" alt="Back, Forward and Refresh in the Preview title bar"><br><b>Back, Forward and Refresh for web pages</b><br>In the title bar of Preview and Program when a Web Browser input is there. Never in the picture you send.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/vptz-surface-en.png" width="420" alt="PTZ Control with a Virtual PTZ input: joystick, zoom fader, Speed and Smooth knobs, presets"><br><b>Virtual PTZ in PTZ Control</b><br>A Virtual PTZ input gets the same control surface as a PTZ camera, without focus: joystick and Home, zoom fader, <b>Speed</b> and <b>Smooth</b> (saved with the input), presets 1–8 and W A S D · Q E keys. Thanks to angeloruggieri (#150).</td>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/tool-bar-en.png" width="420" alt="Bottom bar with pinned tool buttons"><br><b>Tool buttons on the bottom bar</b><br>Optional (<b>⋯ Tools › Show used tools on the bottom bar</b>, off by default): each tool you open keeps a button; right-click › <b>Remove from bar</b>. On a narrow window the buttons become icons. Thanks to otiumvisuals (#147).</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/3.0.2/features-hint-en.png" width="420" alt="Start window with the first-launch note on Turn On Features"><br><b>A first-launch pointer to Turn On Features</b><br>The very first time, the start window points at <b>Turn On Features…</b> once, then never again. <b>Settings › General › Open Turn On Features after [New]</b> (off by default) opens that window after every new project (#142).</td>
    <td width="50%" valign="top"><b>Tally and Companion</b><br><b>Tally</b> turns red as soon as a transition to that camera starts; before, it stayed green until the end. The <b>HongMix Companion module 0.7.0</b> adds Delay, alerts, captions and Virtual PTZ controls. It needs <b>Companion 5.1 or later</b>, and Companion on the same Mac as HongMix needs this version. <a href="docs/manual/en/13-external-control.md">External control</a></td>
  </tr>
</table>

Also in 3.0.2: recordings reach the bitrate you set · **MP4** for new recordings · Replay keeps **30 GB** free on its disk · **Remote Guests return feed in hardware H.264** (option, experimental, #144) · MultiLayout **Animate when going on air** through virtual copies (#145) · a simpler timer behind the clocks (#146) · X-Touch network setup help in Settings › MIDI (#148) · clicks inside input tiles at 80% interface zoom fixed (#149). Thanks to otiumvisuals, basvcds and angeloruggieri. Everything that changed: [CHANGELOG.md](CHANGELOG.md).

> [!IMPORTANT]
> **Before you update:** changing the program format now deletes the old Replay footage the next time Replay records. Commands from the browser's address bar or a bookmark are blocked unless you allow them. Don't open a project that uses Delay in 3.0.1, because the live picture goes out.
>
> **Don't use an iPad as a second screen for the Mac (Sidecar) while you record or stream.** Frames can be lost. Use a wired monitor. The web remote in the iPad's browser is fine.

### How much we tested

Since December 21 we have logged **more than 200 test runs, about 30 hours in total**. Many of them found problems, which we fixed and tested again. These are the results of the build we are releasing (299), on one M1 Max MacBook Pro at 1080p59.94.

| Test | Result |
|---|---|
| One hour of everything at once: two webcams, two streams (1080p + 720p), three recordings, Replay, and two delays changed from 30 to 40 minutes | About 215,800 frames in each of the five files, **0 lost** |
| Sound against picture in every output size, at 59.94, 50, 29.97 and 25 fps | Within 1 ms |
| Macro Panel, in English and Korean | 29 of 29 checks passed in each |
| Receiving SRT at 48 Mb/s | 8,175 frames, none lost, repeated or skipped |
| Starting the app 10 times | 0 frames lost in all 10 |
| Companion 5.2.0 with module 0.7.0 | 49 of 49 checks passed. About 2,800 random key presses: no crash, 1 frame lost once |
| Access from another computer, and passwords | 7 of 7 checks passed |

**To be honest:** the final build ran the one-hour test once. An earlier build lost 4 program frames in this test, and we have not confirmed why. Another lost 16 when an iPad used as a second screen was disconnected and came back, which is why we advise against it above. We have not tested other Macs, a real DeckLink output, or delays longer than 40 minutes. Please try it on your own Mac before an important show, and tell us in [Issues](https://github.com/HongMix/HongMix/issues) if something looks wrong.

## Everything else HongMix already does

<p align="center">
  <img src="docs/screenshots/3.0.0/vptz-demo-en.gif" width="100%" alt="Virtual PTZ demo"><br>
  <sub>Virtual PTZ: cut Host and Guest shots out of one camera and follow each person (video: Artem Podrez / Pexels)</sub>
</p>

<table>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/titles-import-report-en.png" width="100%" alt="H Titles import"><br><b>H Titles</b><br><sub>Drop a PSD, AI, Lottie or AE file, get a broadcast title</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/start-recent-en.png" width="60%" alt="Recent projects"><br><b>Recent projects</b><br><sub>See a thumbnail, open it from the start window</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/ptz-joystick-en.png" width="100%" alt="Virtual PTZ joystick"><br><b>Virtual PTZ joystick</b><br><sub>Drive a virtual camera with joystick and presets</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/features-en.png" width="100%" alt="Turn On Features"><br><b>Turn On Features (⌘N)</b><br><sub>Turn on only what you use, open it right away. Locked while on air</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/new-project-ask-en.png" width="100%" alt="New Project question"><br><b>New Project asks first</b><br><sub>Enter = Cancel, so nothing is erased by accident</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/restore-session-en.png" width="100%" alt="Restore a previous session"><br><b>Restore a previous session</b><br><sub>Pick one of 3 automatic backups on the start window</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/update-badge-en.png" width="100%" alt="Update badge"><br><b>Update badge</b><br><sub>New version notice in the top bar (option, off by default)</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.1/new-button-en.png" width="100%" alt="New button"></td>
    <td width="33%"></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-vptz-en.png" width="100%" alt="Virtual PTZ"><br><b>Virtual PTZ</b><br><sub>Many shots from one camera, auto-follow</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-ai-background.png" width="100%" alt="AI background removal"><br><b>AI background removal</b><br><sub>Keep the people, no green screen</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-captions-en.png" width="100%" alt="Live AI captions + translation"><br><b>Live AI captions + translation</b><br><sub>On-device speech, 37 languages</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-test-signal-en.png" width="100%" alt="Lip-sync measurement"><br><b>Lip-sync measurement</b><br><sub>Test Signal reads A/V offset to the frame</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-scopes-en.png" width="100%" alt="Waveform & scopes"><br><b>Waveform & scopes</b><br><sub>Waveform, parade, vectorscope, histogram</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-ccu-controls-en.png" width="100%" alt="Camera Control (CCU)"><br><b>Camera Control (CCU)</b><br><sub>Paint and expose like an RCP</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-me2-controls-en.png" width="100%" alt="ME 2"><br><b>ME 2</b><br><sub>A second mix/effects bank</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-title-desk-take-bar-en.png" width="100%" alt="H Title Desk"><br><b>H Title Desk</b><br><sub>Data-driven titles: TAKE / NEXT</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-ar-follow.gif" width="100%" alt="AR follow"><br><b>AR follow</b><br><sub>Graphics that follow a person</sub></td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-lipsync-audio-en.png" width="100%" alt="Lip sync for NDI · OMT · SRT"><br><b>Lip sync for NDI · OMT · SRT</b><br><sub>Per-input delay, gap filling</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-replay-en.png" width="100%" alt="Instant replay"><br><b>Instant replay</b><br><sub>Replay → Program transitions</sub></td>
    <td width="33%" align="center" valign="top"><img src="docs/screenshots/3.0.0/g-toolviewer-en.png" width="100%" alt="ToolViewer"><br><b>ToolViewer</b><br><sub>Four tools on one screen</sub></td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/2.8.7/01-multiview-scopes-meters-en.png" width="100%" alt="MultiView"><br>
  <sub>MultiView: cameras, waveform · RGB parade · vectorscope · histogram and audio meters on one screen (video: Pexels)</sub>
</p>

<p align="center">
  <img src="docs/screenshots/3.0.0/main-en.png" alt="HongMix main switcher: inputs, Preview, Program, transitions and the audio mixer" width="100%">
</p>

- ✔ **Every common pipe in and out:** SRT, RTMP, NDI® 6, DeckLink, USB capture, web pages, files and slides, all in one free installer
- ✔ **Broadcast formats:** 1080i50 / 59.94 / 60 on DeckLink and NDI, and a different resolution, scan and rate per output
- ✔ **Blackmagic gear, several of each:** HyperDecks and Videohubs, plus X-Touch / Mackie Control motor faders
- ✔ **Built for "don't drop the show":** pre-flight checks, incident black box, freeze detection and automatic crash recovery (Backstage)
- ✔ **Measured, not guessed:** a built-in Test Signal reads A/V offset and left/right on any path, to the frame
- ✔ **Your muscle memory works:** the familiar switcher layout and shortcuts, plus an HTTP / TCP API and our own Companion module

## What it can do

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/addinput-en.png" width="420" alt="Add Input list"><br><b>Any source, one list</b><br>Camera and USB/UVC capture, SRT caller / listener / rendezvous (with live RTT, loss and a recommended latency), an RTMP server for pushes, NDI® 6, DeckLink, OMT, a Chromium browser with sound, desktop capture, PDF, and PowerPoint / Keynote decks without Office. A <b>Backup input</b> takes over on air when a feed drops and hands back when it returns.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/multiview-en.png" width="420" alt="MultiView editor with scope and meter cells"><br><b>Scopes and meters inside the MultiView</b><br>Any MultiView cell can be a waveform, RGB parade, vectorscope or histogram of Program, Preview or one input, or an audio-meter wall with Master, every bus and every live input (yellow from −18 dBFS, red from −6). The MultiView goes to monitors, Output 2–4, NDI and recordings, so the scopes go with it.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/outputformat-en.png" width="420" alt="Per-output format for an NDI output"><br><b>One show, a different format per output</b><br>Run the show at 1080p50 and send 1080i50 to the DeckLink card and 1080p25 to NDI at the same time. Scaling runs on the GPU; clean ratios (59.94→29.97, 50→25) say so, anything that would judder warns you first. DeckLink only lists modes your card really supports.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.8.8/01-test-signal-en.png" width="420" alt="Test Signal with the L box lit"><br><b>A/V sync and L/R, to the frame</b><br>Add Input › Test Signal: SMPTE bars, a sweep bar and a frame-exact countdown. When the bar hits the left edge, only the left channel beeps, an <b>L</b> box lights and the frame flashes. The gap between flash and beep at the far end is that path's A/V offset, whether it is a recording, a stream or a venue monitor.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/audiomixer-window-en.png" width="420" alt="Audio mixer window"><br><b>A real mixer, not a volume slider</b><br>Master + buses A–G with their own send levels (IEM or stream mixes), noise reduction without added delay, gate, compressor, a parametric EQ you drag over a live spectrum, auto ducking and EBU R128 LUFS. Plug in an X-Touch and the motor faders move, with names and tally color on the scribble strips.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/encoding-en.png" width="420" alt="SRT stream output with CBR encoding"><br><b>Streaming that expects things to go wrong</b><br>Several RTMP / SRT destinations, H.264 or HEVC, CBR or VBR, platform presets, <b>Dual Path</b> to a backup server and an SRT <b>return feed</b> to the field. Up to 6 hours of broadcast delay with one red <b>DUMP</b> back to live, and a 9:16 or 1:1 vertical stream next to the landscape one with a crop you can move live.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/replay-en.png" width="420" alt="Instant Replay window"><br><b>Instant replay, ready for social</b><br>Up to four replay sources, marks, slow motion and optional AI slow motion, exported straight to 16:9, 9:16 or 1:1. Recording rolls over to another disk when one fills up, keeps a backup copy on a second disk and can put each bus on its own audio track.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/hyperdeck-en.png" width="420" alt="HyperDeck window"><br><b>Blackmagic decks and routers in the same app</b><br>Add as many HyperDecks (port 9993) and Videohubs (port 9990) as you need. An input linked to a deck shows the deck name, current clip, time left and REC / ⏮ / ▶⏸ / ⏭ on its tile, and plays when it goes to Program. Every HyperDeck / Videohub API call takes <code>Device=</code>.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/ptz-window-en.png" width="420" alt="PTZ control window"><br><b>PTZ cameras that follow the presenter</b><br>VISCA over IP (Sony, UDP 52381), VISCA TCP (PTZOptics, 5678), VISCA UDP (1259) and NDI PTZ, with presets and a joystick. Press <b>Track</b> and the camera follows the person nearest the middle using on-device Vision; it can keep their size with zoom, lock pan or tilt, and stops the moment you touch the joystick, a preset or Home.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/restoring-en.png" width="420" alt="Recovery banner while the show is restored"><br><b>Crashes become a two-second hiccup</b><br>With the Backstage safety net on, HongMix relaunches itself after a crash (measured about 2 s after a <code>kill -9</code>); the moderator link never goes down. Turn on <b>resume</b> and it also brings back streams, recordings (in a new file), NDI / DeckLink outputs, MultiCorder, overlays and video positions. Optional freeze detection restarts it when the window and picture both stop for 10–30 s.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/healthbanner-en.png" width="420" alt="System health banner in the top bar"><br><b>It watches the Mac, not just the show</b><br>A Pre-show Check at launch (load, battery, heat, network) and a Pre-flight Check before air (outputs, backups, SRT quality, disks, silence, clipping). If a macOS widget starts stalling the window, a banner names the cause and Mac Cleanup restarts only the widget helpers. An incident black box keeps about 10 s of Program around every drop or loss, with an SRT verdict.</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/remote-en.png" width="420" alt="Remote control settings"><br><b>Control it from anything</b><br>The HTTP 8088 / TCP 8099 API and the HongMix Companion module for Stream Deck; MIDI learn with LED tally. Phones get a web remote, red / green tally pages, a moderator page with stage timer and messages, a mixer page for the sound engineer and a Video Cue inbox where editors upload clips. Every page has its own switch and key.</td>
  </tr>
</table>

<details>
<summary><b>More screens</b></summary>

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/videosettings-en.png" width="420" alt="Video settings with frame-rate notes and scan"><br>Settings › Video: frame rates with short notes, and Scan (p / i)</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/cellpopup-en.png" width="420" alt="MultiView cell popup"><br>MultiView cell popup: source, scope or meter per cell</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/blackmagic-en.png" width="420" alt="Blackmagic device settings"><br>Settings › Blackmagic: several HyperDecks and Videohubs</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/videohub-en.png" width="420" alt="Videohub router window"><br>Videohub routing with one tab per router</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/talentcue-en.png" width="420" alt="Talent Cue window"><br>Talent Cue: stage timer and presenter messages</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/videocue-en.png" width="420" alt="Video Cue window"><br>Video Cue: GO / STOP / PANIC cue lists</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/multilayouts-en.png" width="420" alt="MultiLayouts window"><br>MultiLayouts: eight-box scenes with animated changes</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/rundown-window-en.png" width="420" alt="Rundown window"><br>Rundown / cue sheet</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/datasources-en.png" width="420" alt="Data Sources window"><br>Data Sources: Excel, JSON, XML/RSS, text, Google Sheets</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/scopes-window-en.png" width="420" alt="Scopes window"><br>Scopes window: waveform, parade, vectorscope, histogram</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/cleanup-en.png" width="420" alt="Mac Cleanup panel"><br>Mac Cleanup: find and restart stalling widget helpers</td>
    <td width="50%" valign="top"><img src="docs/screenshots/2.9.0/done-en.png" width="420" alt="Recovery complete banner"><br>Recovery banner after the show is back</td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><img src="docs/screenshots/2.9.0/topbar-en.png" width="100%" alt="Top bar"><br>Top bar</td>
  </tr>
</table>

</details>

## What's inside

| Area | Features |
|---|---|
| **Inputs** | Cameras & capture cards (FaceTime, iPhone Continuity, USB HDMI), **SRT** listener/caller/rendezvous, **RTMP** server, URL/UDP/HLS, **NDI®**, **Blackmagic DeckLink**, **OMT** (external libomt), media and **List** inputs, images/PDF/slides, titles, **Clock**, **Test Signal** (bars, sweep / flash A/V sync, countdown), screen/window capture, **web browser** (Chromium, with audio), audio devices, **Remote Guests** (VDO.Ninja, waiting room, stage / green-room groups; off by default), virtual inputs, backup input on signal loss, per-input **Never on air** |
| **Switching** | Cut, 4 transition slots, T‑bar, stingers, **8 overlay channels**, FTB, **triggers**, **rundown (cue sheet)**, scheduler, scripts, Quick Play, Video Cue lists/groups, MultiLayout scenes, **ME 2** (a second mix/effects bank with Master Overlays, off by default) |
| **Picture & titles** | Metal GPU compositing, **layers** (2/4/9/16‑split, PIP), MultiLayouts, color correction, classic/advanced chroma key, AI background removal, AI upscaling, **3D LUTs (.cube)**, output rotation/mirroring, **scopes** (window and MultiView cells), titles, **Scoreboard** (score, period, game clock), Data Sources tickers, **H Title Desk** (TAKE / OUT / NEXT), **data-linked titles**, **vMix GT title import** (experimental) |
| **Audio** | Master + buses A–G, per-input bus send levels, bus names/colors, input noise reduction, **detailed parametric EQ + live spectrum**, compressor / gate / delay, experimental **Audio Unit effects**, **auto ducking**, EBU R128 **LUFS**, per-channel interface inputs, **Mackie Control / X-Touch** motor faders and scribble strips, headphone monitor, **MultiView audio meters** |
| **Output** | Per-output source/overlay selection, RTMP / SRT with **dual path** and **return feed**, platform recommendations, **9:16 / 1:1 reframing**, recording (H.264 / HEVC / ProRes) with resolution/half-fps and **multitrack audio**, **closed captions** (CEA-608, H.264), **broadcast delay + DUMP**, MultiCorder, NDI/OMT/DeckLink with **per-output format** (size, p/i, rate; OMT progressive only), **interlaced output** (1080i50/59.94/60, 576i50, 480i59.94), **Aux** outputs that follow Output 2–4, MultiView/Talent/display windows, independent canvas size and frame rate |
| **Intercom & show safety** | Intercom on phones (talk, call, tally, Program picture, read-only ATEM/TSL tally), recording pause, Status Light, Show Lock |
| **PTZ** | VISCA over IP (Sony), VISCA TCP (PTZOptics), VISCA UDP, NDI PTZ, and Virtual PTZ inputs; presets, joystick, **person tracking** (on-device Vision) with size hold and pan/tilt lock, control-surface style |
| **Camera control** | **CCU** panel like an RCP (Blackmagic, VISCA incl. Sony FR7 / BRC paint, Panasonic AW, Canon PTZ), camera wall, HongMix Correction; **Virtual PTZ**: several inputs cut out of one camera, person follow A–D |
| **Ops tools** | Pre‑show and Pre‑flight checks, **Encoding Test**, **Frames lost** and **REC STOPPED** notices, USB speed warning, SRT dashboard, incident black box, redacted app log, three session backups, **freeze detection and automatic show recovery** (Backstage), Mac Cleanup and system-health banner, storage and recording cleanup, live captions/translation, Replay with **Delay** per channel, data sources, Video Cue, Talent Cue, teleprompter, **Test Signal with TEST SIGNAL warnings** |
| **Control** | HTTP 8088 / TCP 8099 API, HongMix Companion module (Companion 5.1 or later) and `/companion.json`, phone tally, web remote, protected Video Cue/Audio Mixer/Talent links, **one-page web-server controls and self-check**, per-page switches, full-screen moderator page, **37 caption languages**, **access control** (local/network/links-only, IP allow list, password, opt-in `X-HongMix-Key` for web pages on this Mac), MIDI, Videohub and HyperDeck (several of each), Remote Studio |
| **Language** | English / 한국어 / Nederlands / Français / Español / Polski / हिन्दी, switchable live |

<details>
<summary><b>Feature guide</b>: what each part does, where to find it and where its limits are</summary>

**Inputs**
- **Cameras and capture cards** (Add Input › Camera, ⌘I): built-in and Continuity cameras and UVC capture devices. **Auto** format matches the program frame rate; camera and audio device can be paired automatically.
- **Files**: drag videos, images, a photo folder or a PDF onto the input area. Option-drop several videos for one **List** input. MP4, MOV (incl. ProRes 4444 with alpha), MXF, TS, MKV, AVI, MP3 and WAV. PowerPoint, Keynote and ODP slides are converted with Quick Look (no Office needed; animations are not kept).
- **SRT / RTMP / URL**: SRT caller, listener or rendezvous with passphrase and Stream ID; RTMP server to receive a push; RTMP / HLS / HTTP / RTSP / UDP / TCP URLs. Recent and saved SRT connections; while connected, the settings show RTT, loss and a recommended latency (**Use Recommended**).
- **NDI®** (NDI 6 runtime included) with low-bandwidth mode and extra discovery IPs for other subnets. If a receiver finds HongMix but stays black, set **Settings › Network › NDI connection** to **TCP only** (default: Automatic; takes effect at the next start; your own NDI config file is not changed). **OMT** needs two libraries you install yourself (see Extra installs).
- **Desktop / window capture** with app or system audio and cursor; needs Screen & System Audio Recording.
- **Web browser**: built-in Chromium with sound and transparent backgrounds; click and type into the page on a monitor.
- **Color, Clock and Test Signal**: color bars, solid or transparent color; a clock / countdown / stopwatch / studio clock that is **never on air** by default (MultiView and monitors only); the **Test Signal** (bars, sweep / flash A/V sync with L/R, countdown).
- **Audio Input**: choose a stereo pair or a mono channel of an interface, or add every channel as its own strip. Other rates are converted to 48 kHz.
- **Virtual input**: the same picture as another input with its own position, crop and layers, without decoding it twice.
- **Remote Guests** (off by default): guests call in through VDO.Ninja with a link, wait in a waiting room and are put on a guest input; groups can separate the stage and the green room. Needs internet.
- **Signal loss / failover**: per live input, a picture to show on loss and a **Backup input** that takes over on air and hands back when the signal returns.

**Switching**
- Prepare in **PREVIEW**, send to **PROGRAM** with **CUT** (Space), **AUTO**, **Quick Play** (Return) or the T‑bar. Four transition slots, 0–5 s each; **⌥1–4** run a slot directly.
- **Stingers** play a media input once with a cut point. **FTB** fades picture and sound.
- **Overlays 1–8**: click 1–8 on a tile to put it over Program (lower thirds, logos, PIP); effect, duration and PIP position per channel in Tools › Overlay Settings.
- **Triggers** run any function when an input goes on or off Program or an overlay, ends, or its countdown reaches 0, with an optional delay.
- **Rundown / Cue Sheet**, **Scheduler** (functions at set times or days) and **Scripts** (one API function per line plus `Sleep`).
- **Video Cue**: cue lists with groups, fades, in/out points, end actions and **GO / STOP / PANIC**; several outputs, per-output frames, background, test card and a protected phone link. **GO never waits** for the media check.
- **MultiLayouts**: up to eight boxes per scene; scenes change with fly-in, grow, fade or cut; **TAKE** puts a prepared scene on air.
- **Scoreboard**: a scoreboard title with score, period and game clock, run from its module column or the `Scoreboard*` API.
- Shortcuts use the familiar switcher keys and can be changed in Settings › Shortcuts.

**Picture**
- **Position** editor on the picture (drag, resize, crop) with exact pixel values, Fit / Fill / Stretch and separate X / Y zoom.
- **Layers**: up to 10 per input; templates for 2 / 3 / 4 / 9 / 16-split, 1+3, 1+5 and PIP, auto-assign, gap, border, align and distribute, snap, crop, lock and saved placement presets.
- **Color Adjust**: exposure, contrast, highlights, shadows, temperature, tint, saturation, hue and lift / gamma / gain, plus **3D LUT** (`.cube`, 0–100%) for Log cameras.
- **Key**: classic or advanced chroma key and **AI background removal** (transparent, blur or image background). Tested limit at 1080p59.94: four keyed HD or two keyed 4K sources.
- **AI Upscaling** for low-resolution sources (macOS 26 or later); it only works while the input is on Program, Preview or an on-air layer.
- **Canvas**: any size up to the UHD pixel count, 1–120 fps; 9:16 canvases are experimental. Outputs can be rotated or mirrored on their own.
- **Scopes**: waveform, RGB parade, vectorscope and histogram in their own windows (**+** for more), and since 2.8.7 as MultiView cells.

**Audio**
- **Master and buses A–G**; send each input to Master and buses with **M / A / B …**; Solo to headphones; **Audio Auto** follows video.
- **Own level per bus**: pick a bus at the top of the mixer and the input faders set levels into that bus only (for IEM or stream mixes); bus names and colors.
- **FX per strip**: noise reduction (inputs only, 3–24 dB, no added delay), gate, EQ and compressor; the **detailed EQ** has a curve and live spectrum. Gain up to +24 dB.
- **Auto ducking** (presenter mic lowers music; −15 dB by default), **LUFS** metering.
- **Audio Unit effects** (experimental, off by default): Apple's built-in effects and user-installed AU effects run in a separate process; a slow or crashing plugin is skipped. VST / VST3 are not supported.
- **X-Touch / Mackie Control**: motor faders follow the input strips and Master, scribble strips show name, number and tally color, MUTE / SOLO / SELECT / REC with LEDs, bank paging (Settings › MIDI).
- **Share the mixer**: a protected link gives a sound engineer faders, meters, mute, solo and bus keys on a phone or laptop.

**Output**
- **REC**: MP4, MOV or MPEG-TS with H.264, HEVC or ProRes 422; smaller recording size or half frame rate; new file every N minutes; backup recording to a second disk; continue on another disk when full; buses as extra audio tracks; **Test disk speed**. New recordings are MP4 unless you change it. Stopping a running recording or stream asks first.
- **STREAM**: several RTMP / SRT destinations, H.264 or HEVC, VBR or CBR, a platform list with recommended settings, **Dual Path** to a backup server, **broadcast delay** (5 s – 6 h) with **DUMP**, and **9:16 / 1:1 reframed** streams (crop, blur or black fill, live crop position). The stream monitor shows bitrate, drops, SRT RTT / loss and reconnects. A **Return feed** sends Program back to the field as an SRT listener.
- **EXTERNAL**: NDI and DeckLink outputs with optional Fill & Key; each output can carry Program, Preview, a MultiView, Output 2–4 or one input, with chosen overlays left out. Since 2.8.9 each one can send its own resolution, p/i and frame rate, and the project can run interlaced (1080i, 576i, NTSC 480i on NDI).
- **DISPLAY / output windows / MultiViews**: per-monitor source, **Identify monitors**, seven MultiView layouts with labels, scope cells and audio meters; a MultiView lowers its frame rate before Program does under heavy load.
- **Aux**: an output or monitor set to “Output N (Aux)” follows Output 2–4, so changing Output N's source changes it too.
- **MultiCorder** records chosen inputs to separate files (HEVC + MP4 in a new project).
- **Remote Studio** links two HongMix Macs over SRT, each sending the other a mix-minus.

**Ops tools and safety**
- **Pre-show Check** at launch (Mac load, battery, thermal, network, optional speed test) and **Pre-flight Check** for the show (outputs, backups, SRT quality, disks, silence, clipping) in green / yellow / red.
- **Encoding Test** (Pre-show Check… › **Open**): how much your Mac can encode, and what a planned show would use. Only clicks ask before going past 100%; shortcuts, the API and Companion start right away.
- **Quit asks first** while recording, streaming, a monitor or LED wall output or Remote Studio is running, or when quitting would delete Replay footage. Return and Space mean Cancel.
- **Do Not Disturb** on at open and off at quit, with a top-bar button.
- **Incident Log (black box)**: while streaming or recording, signal loss, drops, silence, SRT loss and output errors are saved with Program pictures from about 10 s around them, plus an SRT verdict (`~/Movies/HongMix/Incidents`).
- **Crash safety net (Backstage)** relaunches HongMix after a crash, keeps the moderator link alive and, with **auto recovery**, brings back streams, recordings (in a new file), NDI / DeckLink outputs, MultiCorder and overlays; **freeze detection** restarts HongMix when window and picture stop for 10–30 s. Off by default.
- **Storage** settings: space used, automatic incident-record cleanup, cache clearing, replay buffer cleared on quit; recordings are never deleted automatically.
- **Instant Replay**: up to four sources, marks, slow motion and AI slow motion (off by default, GPU-heavy), export in 16:9, 9:16 or 1:1. Records up to 1080p. How much disk it leaves free: Replay settings › Storage › **Space to Keep Free**.
- **Delay**: Replay channel A or B plays the Replay recording behind live. The longest delay depends on the disk and is shown as **max**.
- **Live captions** on the Mac (Speech Recognition): 37 spoken languages, 18 translation targets, styles, an `.srt` file per session.
- **Talent Cue**, **Teleprompter** and **Data Sources** (Excel, JSON, XML/RSS, text, Google Sheets) for titles and tickers.

**Control**
- **HTTP 8088 / TCP 8099**: the HongMix Companion module and Stream Deck connect by pointing them at the Mac. Every function is listed in [docs/FUNCTIONS.md](docs/FUNCTIONS.md); the XML state adds Video Cue, MultiLayout, output, HyperDeck and Videohub blocks for feedback.
- **Settings › Web server** lists every web page and port (web remote, API, TCP, moderator, Video Cue, mixer, teleprompter, inbox, tally, Backstage link) with copy / new link, an on/off switch each and **Check all**.
- **Web remote** works on a laptop, iPad or phone; **tally** pages show red / green per camera (red from the start of a transition) and cannot switch anything.
- **PTZ**: VISCA over IP (Sony, UDP 52381), VISCA TCP (PTZOptics, 5678), VISCA UDP (1259) and NDI PTZ; presets, joystick, control-surface style and **person tracking** (follows the person nearest the middle, optional size hold by zoom, pan or tilt lock; joystick, preset or Home stops it).
- **MIDI**: learn mode, templates and LED tally. **Videohub** routing and **HyperDeck** transport (several of each, off by default).

</details>

## 5-minute start

1. **Install.** Download the PKG from [Releases](https://github.com/HongMix/HongMix/releases/latest) and open it. The first time, if macOS blocks HongMix, use **System Settings › Privacy & Security › Open Anyway** (see [Install](#install)).
   - **No cameras yet?** **Help › Try a Demo Project…** opens a ready-made News, Talk Show, Sports, Concert or Basic show with all outputs off, and **Back to My Project** brings your own project back.
2. **Add inputs.** **Add Input** (⌘I): a camera, an SRT or NDI feed, a file, a web page, or a **Test Signal**. Drag files straight onto the input area.
3. **Set up outputs.** **STREAM ⚙** (pick a platform for recommended settings), **REC**, **EXTERNAL** (NDI / DeckLink) or **DISPLAY** for a monitor. Run **Pre-flight Check** and fix anything red.
4. **Go live.** Click a tile to put it in Preview, press **Space** to CUT (or Return for Quick Play), start STREAM / REC. Turn on **Settings › General › Crash safety net (Backstage)** for automatic recovery.

## Measured, not promised

Numbers from our own test runs on an Apple Silicon MacBook. Your Mac, sources and network will differ; please share yours.

| Test | Result |
|---|---|
| 15-minute stress test (2.8.8 and 2.8.9) | **0** Program frame drops |
| Render time at 1080p59.94 | about **1.5 ms** per frame on average |
| A/V sync in recordings, Test Signal at 29.97 and 59.94 fps (2.9.0) | **+0.1 ms** (2.8.8: +148 ms / +50 ms) |
| A/V sync in recordings, 59.94 media clip (2.9.0) | **−0.9 ms** |
| Crash recovery (`kill -9`, Backstage on) | HongMix back up in about **2 s**, show restored |
| Recording at the moment of the crash | file intact up to about **2 s** before the crash; with resume on, recording continues in a new file |

## Known limits

- **The phone intercom** needs the internet and free external services. Up to 16 phones; above 10, sound may break up. Not yet checked with a real iPhone, a switch between Wi-Fi and mobile data, Bluetooth earphones, or real ATEM/TSL switchers.
- **OMT output** is not yet checked over a wired network or with other makers' OMT products.
- **Closed captions are CEA-608 only** (English and Western European letters), H.264 streams and recordings only; not on NDI, DeckLink, HEVC or ProRes, and not on an output that shows a Delay channel. Checked by reading them back from recordings and local RTMP / SRT loopback streams, not yet on YouTube or a real player.
- **How much a Mac can encode differs from Mac to Mac.** We have measured one so far (MacBook Pro, M1 Max, 32 GB). Run the Encoding Test on yours.
- **Delay needs the Replay recording.** The delay fills again from the start after a restart.
- **Companion module 0.7.0** needs Companion 5.1 or later and has not been tried on a real Stream Deck.
- **Interlaced is for DeckLink and NDI only.** Recording, streams and MultiView stay progressive at the same rate.
- **Automatic recovery needs Backstage**, which is off by default (**Settings › General › Crash safety net**). Bringing streams and recordings back after a restart is a separate switch (**After a restart, resume streams, recordings and overlays**), also off by default. Quitting from the menu never triggers a restore, and Replay recording is not restarted.
- **Interlaced output has not yet been checked on a real DeckLink card in this round**; HyperDeck, Videohub and X-Touch were tested with simulated devices. Reports from real hardware are very welcome.
- **Media files: when HongMix re-aligns a file's sound to the picture, you may hear a short click.** A fix is planned.
- Ad-hoc signed, not notarized yet, so macOS asks once on first launch.
- **New in 3.0.0, not yet checked on real equipment:** CCU with real cameras (tested with simulated cameras), Virtual PTZ follow in a live show (tested on recorded footage; in a wide shot one of four people can be missed now and then), vMix GT import with many real titles. Sony Alpha / Cinema Line control is not in the download (Sony's SDK can't be shared).

## Latest version

> **3.0.7** (latest release): intercom on phones, recording pause, OMT output, Status Light, Show Lock, four new demo shows.<br>
> **3.0.6**: VBR streams on a slow line lower their quality instead of skipping pictures, SRT input and uneven cameras play evenly.<br>
> **3.0.5**: fixes for stability, titles and sound, one encode for outputs with the same settings, DeckLink and UltraStudio support back (not tested with real hardware yet), Companion module 0.7.2.<br>
> **3.0.4** (hotfix): update with one button from inside HongMix, and a correct "up to date" answer right after launch.<br>
> **3.0.3**: a new Replay window, a sound choice for every camera, editable IN / OUT on saved clips, tools pinned to the bottom bar, Web Browser input and security fixes.<br>
> **3.0.2**: Delay in Replay (per channel; idea by Doug of PokerGO) and per-channel CAM buttons, Encoding Test with a question before too much, Frames lost and REC STOPPED notices, closed captions (CEA-608) per stream / recording output, first-launch pointer to Turn On Features, option to open it after [New], Virtual PTZ in PTZ Control, tool buttons on the bottom bar, hardware H.264 return feed for Remote Guests, Companion module 0.7.0.<br>
> **3.0.1**: H Titles (PSD / AI / Lottie / AE import), Try a Demo Project, Find Path for data sources, Virtual PTZ joystick, recent projects, Restore a previous session, Turn On Features (⌘N), [New] button that asks first, stability fixes.<br>
> **3.0.0** (includes the unreleased 2.9.6): ME 2, Camera Control (CCU), Virtual PTZ, H Title Desk, data-driven titles, vMix GT import, RTMPS certificate check, lip sync for network inputs, Audio Player, Replay → Program with stingers, smoother tiles.<br>
> **2.9.1** (includes 2.9.0): A/V Sync Measure (flash + beep, or Lip Sync Check from faces), per-input audio delay up to 6 s with a slider, NDI health, phone pages (push, tally vibrate, home-screen app, roles), new-version notice, lighter input tiles (0 drops vs 34 in the same 15-min stress test).<br>
> **2.8.9**: recording A/V sync fixed, interlaced output on DeckLink / NDI, per-output resolution, scan and frame rate.<br>
> Every version, with screenshots: **[CHANGELOG.md](CHANGELOG.md)** · [Releases](https://github.com/HongMix/HongMix/releases)

## Your MacBook is now a switcher.

For years, the answer to "can I run my live show on a Mac?" was **"get a Windows PC."**

HongMix changes that. It is a live production switcher written from scratch for Apple Silicon:
- Metal for the picture
- VideoToolbox for encoding
- CoreAudio for the sound

No Windows PC. No virtual machine. No Rosetta.

Open the lid. Plug in your camera, your SRT feed and your NDI sources. Go live.

- **1.5 ms** average render per frame at 1080p59.94, **0 dropped frames** on an M‑series Mac
- **Almost zero setup:** FFmpeg, SRT, the NDI® runtime and a Chromium web engine are all inside one installer. Only optional extras need their own install: the OMT library for OMT, and Blackmagic Desktop Video for DeckLink cards (see "Extra installs").
- **Your muscle memory still works:** the familiar switcher layout and shortcuts, and an HTTP/TCP API that Bitfocus Companion and Stream Deck drive directly

## Why I built this

Hi, I'm **Hong Seunghoon (홍승훈)**, a broadcast engineer from Korea. I work on live productions, SRT/LiveU remote contribution and the systems behind them.

I love the Mac. And I love **vMix**. For many of us it's the tool that taught us how live production should feel. HongMix is built with deep respect for it: vMix was my reference for the layout, the workflow and the API. I wanted that same experience on the machine I carry every day.

I didn't build this to sell anything. I built it **for broadcast engineers around the world** who have wished, at least once, that their Mac could do the job. Now it's in your hands. Please break it, push it, and tell me what you think.

> I love broadcasting, and I love technology. I respect your opinions. — Hong Seunghoon

<p align="center"><img src="docs/screenshots/hongmix-program.jpg" alt="Program output (1080p59.94)" width="80%"><br><sub>Program output (1080p59.94)</sub></p>

## Tested so far

Confirmed working on Apple Silicon:
- SRT in/out
- RTMP in/out
- NDI® send/receive (NDI 6)
- Built-in FaceTime camera, iPhone camera and a low-cost **USB HDMI capture card** are detected
- **Blackmagic DeckLink:** SDK build integration and input/output configuration are implemented; physical hardware validation is pending
- Web browser input with audio
- Media and list playback
- H.264 recording with multitrack audio
- Layers and LUTs
- Broadcast delay
- HTTP/TCP control API and a Companion module
- Recording A/V sync (2.8.9): media files and Test Signal within ±6 ms at 23.976–59.94 fps
- Test Signal sound at 29.97 and 59.94 fps (2.9.0): +0.1 ms in recordings
- Test Signal: frame-exact countdown and same-sample beeps in recordings at 23.976, 25, 29.97, 50 and 59.94 fps

Not yet confirmed on real hardware: see [Known limits](#known-limits).

**Please help test.** It's a beta, and I can only test what's on my desk:
- Your capture cards and cameras
- Real-world SRT / RTMP / NDI links (LiveU, OBS, other switchers)
- Companion / Stream Deck
- Multi‑hour shows
- Other Mac models

"It works on my M2 Air with an Elgato" is a great report too. → **[Open an issue](https://github.com/HongMix/HongMix/issues/new/choose)**


## FAQ

**I use vMix on Windows. Can I work the same way on a Mac?**
HongMix borrows vMix's layout and API with deep respect, so the workflow feels familiar on a Mac. It isn't meant to replace vMix, which is an excellent product. It's for the times when all you have is a MacBook.

**Is there a free live switcher for MacBook with SRT and NDI?**
Yes, that's exactly what HongMix is:
- SRT listener/caller in and out, with link stats
- NDI® in/out
- RTMP in/out
- Recording
- All in one free installer

**Does it work with Bitfocus Companion and Stream Deck?**
Yes. Use the HongMix Companion module (HTTP 8088, live feedback) with Companion 5.1 or later. If Companion runs on the same Mac as HongMix, use module 0.7.0 with HongMix 3.0.2. The API also works with tools made for vMix, so existing buttons keep working after changing only the IP.

**Can I use LiveU / SRT feeds, capture cards, DeckLink or an iPhone as a camera?**
- SRT feeds (e.g. LiveU): connect as caller or listener.
- Blackmagic DeckLink: SDK integration and input/output configuration are implemented; physical hardware validation is pending.
- USB HDMI capture cards: standard (UVC) cards show up as cameras. A low-cost USB card has been confirmed; Elgato, Magewell and others should work the same way, and reports are welcome.
- iPhone: works via Continuity Camera.

**How do I check lip sync and left/right on a new setup?**
Add a **Test Signal** (2.8.8), put it on Program and look at the far end: the white flash and the beep should arrive together, and the left beep should come with the lit **L** box. The gap between them is the A/V offset of that path.

**Is it OBS?**
No. OBS is a great streaming encoder. HongMix is a classic production switcher: Preview/Program, transitions, overlays, multi-bus audio, titles and a control API.

**Which Macs?** Any Apple Silicon Mac on macOS 14 or later. Intel Macs are not supported.


## Install

> **First install — what you may need to add, per device**
> - **NDI®**: nothing to install. The runtime ships inside the app.
> - **Blackmagic DeckLink / UltraStudio**: install Blackmagic **Desktop Video** first. Without it, no DeckLink devices are listed.
> - **OMT (Open Media Transport)**: put `libomt.dylib` and `libvmx.dylib` in `/usr/local/lib` yourself ([manual](docs/manual/HongMix-Manual.en.md#omt)).
> - **macOS permissions**: macOS asks the first time HongMix uses the camera, microphone, screen recording or the local network. If you declined, turn it on in System Settings › Privacy & Security and reopen HongMix.
> - HongMix starts fine without any of this hardware. Install only what you need, when you need it.

### Requirements

| | Needed |
|---|---|
| **Mac** | Apple Silicon (M1 or later). Intel Macs are not supported. |
| **macOS** | 14 Sonoma or later. Live captions use a newer engine on macOS 26; AI Upscaling needs macOS 26. |
| **NDI®** | Nothing to install: the NDI 6 runtime is inside the app (2.8.x ships NDI 6.4). NDI Tools are optional, for testing. |
| **DeckLink / UltraStudio** | Blackmagic **Desktop Video** driver. |
| **OMT input and output** | `libomt.dylib` and `libvmx.dylib` (v1.0.0.19) in `/usr/local/lib`, see the [manual](docs/manual/HongMix-Manual.en.md#omt). |
| **Phone intercom** | Internet and free external services (GitHub Pages, VDO.Ninja, Cloudflare). Earphones recommended on the Mac and phones. |
| **Live captions** | Speech Recognition permission. Recognition runs on the Mac. |
| **Remote Guests** | Internet (it uses the external VDO.Ninja service). Off by default. |

1. Download the latest **HongMix DMG or PKG** from [Releases](https://github.com/HongMix/HongMix/releases/latest). Requires macOS 14+ and an Apple Silicon Mac. The PKG is recommended; it installs into Applications.
2. Double‑click it and install.
3. The first time you open HongMix, macOS may show “Move to Trash” or “Cancel”, because HongMix is ad-hoc signed and not yet notarized by Apple. Open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. Advanced users can instead run `xattr -dr com.apple.quarantine /Applications/HongMix.app`.

Manuals: [English](docs/manual/HongMix-Manual.en.md) · [한국어](docs/manual/HongMix-Manual.ko.md) (plain-text copies: `docs/HongMix-Manual-EN.txt`, `docs/HongMix-설명서.txt`)

### Extra installs and setup

| You want to use | What to do | Otherwise |
|---|---|---|
| Everything basic (cameras, SRT/RTMP, NDI, web browser, recording, streaming, Test Signal) | Nothing. It's all in the installer | — |
| **OMT input and output** | Install `libomt.dylib` and `libvmx.dylib` as described in the [English manual](docs/manual/HongMix-Manual.en.md#omt); allow Local Network | HongMix says the library was not found, and it does not start |
| **Blackmagic DeckLink cards** | Install Blackmagic **Desktop Video** from Blackmagic Support | No DeckLink devices listed |
| **Companion / Stream Deck** | **Settings › Web server**: remote control on; allow **Devices on the network**. Use the HongMix module | No connection; **Links only** does not permit Companion |
| **HongMix Companion module** | Companion 5.1 or later; import `hongmix-switcher-<version>.tgz` (0.7.0 for HongMix 3.0.2) from the release (Modules › Import module package); see the manual | Check the IP, port 8088 and the password |
| **Web remote, Talent / Video Cue / Mixer links** | Remote control on in **Settings › Web server**; choose **Links only** if only protected links should open | Links do not open |
| **HyperDeck / Videohub** | Settings › Blackmagic: turn on **Use HyperDecks** / **Use Videohub routers**, then add each device by address (ports 9993 / 9990) | Tools stay hidden |
| **X-Touch / Mackie Control** | Settings › MIDI: turn on Mackie Control and pick the port | Faders do not move |
| **Desktop Capture** | Allow Screen & System Audio Recording, then reopen HongMix | Screen Recording permission warning |
| **A/V sync measure (precise)** | One output to send the test signal (DeckLink, NDI) and one input that receives it back (a camera filming the monitor, or a cable loopback) | Start is refused, with the reason |
| **A/V sync measure (face)** | Nothing. Uses the Mac's built-in face detection. Needs 8 s or more of one person talking to camera | Shows "Can't tell" |
| **Phone home-screen app, push, hold to run** | Turn on remote control in Settings › Web server, then **Add to Home Screen** in the phone browser. Push and hold-to-run are options on the same screen (off by default) | Works as a normal browser page, as before |
| **Google Sheets data source** | Share the sheet as **Anyone with the link** | HTTP 401/403 |


## macOS permissions

HongMix asks macOS the first time you use each feature (System Settings › Privacy & Security):

| Feature | Permission |
|---|---|
| Desktop Capture input, system audio | **Screen & System Audio Recording** |
| Camera / capture-card input | Camera |
| Audio Input (microphone, interface), capture-card audio, the Mac's intercom microphone | Microphone |
| NDI and OMT discovery, SRT/RTMP receive, remote control, Companion | Local Network |
| Live captions | Speech Recognition |
| Do Not Disturb on open/quit (optional) | Approve the HongMix shortcut once (Shortcuts) |

HongMix does not use Accessibility permission. After switching a permission on, **quit and reopen HongMix**; macOS applies screen recording only when an app starts.

**Desktop Capture says "Screen Recording permission needed" although HongMix is switched on?**
macOS ties the permission to the app's signature. Releases are ad-hoc signed (not notarized yet), so after an update
macOS may treat HongMix as a new app while System Settings still shows the old "HongMix" switched on. Fix it once per update:

1. Quit HongMix.
2. In Terminal: `tccutil reset ScreenCapture com.hongseunghoon.HongMix` (clears HongMix's entry only).
3. Open HongMix, add **Desktop Capture**, choose **Open System Settings** and switch HongMix on.
4. Quit and reopen HongMix.


## Build from source

### Prerequisites

| | Version / source |
|---|---|
| Mac | Apple Silicon, macOS 14 or later (the app targets macOS 14.0, arm64 only) |
| Toolchain | Apple Command Line Tools with a Swift 6 compiler (built in Swift 5 language mode; tested with Swift 6.4). Full Xcode is not required. |
| Homebrew | `pkgconf srt dav1d opus libvpx openssl@3` (installed by `build-ffmpeg-lgpl.sh`), `cmake` (CEF), `dylibbundler` and `xcodegen` (installed by `make-dmg.sh`) |
| FFmpeg | LGPL build from source, `scripts/build-ffmpeg-lgpl.sh` → `build/ffmpeg-lgpl` (FFmpeg 8.0 by default, or `FFMPEG_VERSION`) |
| CEF | `scripts/fetch-cef.sh` → `ThirdParty/cef` (current stable macOS arm64 minimal build). Without it the browser input is missing. |
| NDI SDK for Apple | 6.4.0 or newer in `/Library/NDI SDK for Apple`. `make-dmg.sh` bundles its runtime and stops if it is older. |
| DeckLink SDK | Desktop Video SDK (16.0 tested), `Mac/include` copied to `ThirdParty/DeckLinkSDK/include` |
| cloudflared | `scripts/cloudflared.sh get` → `ThirdParty/cloudflared` (fixed version, checked). Gives the phone intercom its temporary web address. `make-dmg.sh` stops without it. |
| OMT | Optional, `scripts/fetch-omt.sh`; public releases do not bundle it |

A fresh clone still builds without CEF, the DeckLink SDK or `build/ffmpeg-lgpl`, but the app then silently lacks the browser input or DeckLink. Check the build log before you ship a build.

```bash
xcode-select --install                 # Command Line Tools (Xcode not required)
./scripts/build-ffmpeg-lgpl.sh         # LGPL FFmpeg → build/ffmpeg-lgpl (once)
./scripts/fetch-cef.sh                 # Chromium Embedded Framework → ThirdParty/cef (once)
./scripts/cloudflared.sh get           # helper of the phone intercom → ThirdParty/cloudflared (once)
./scripts/build-cli.sh                 # → build/cli/HongMix.app
./scripts/make-dmg.sh                  # → build/dist/HongMix-<version>.dmg / .pkg
brew install ffmpeg srt pkgconf        # needed by scripts/test-all.sh
bash scripts/test-all.sh               # CI runs the same app-free tests
HONGMIX_SIGN_ID="Apple Development: …" ./scripts/build-cli.sh  # optional fixed signing identity
./scripts/fetch-omt.sh                 # optional OMT libraries for your own build
```

`make-dmg.sh` signs ad-hoc by default. To keep macOS permissions across your own local builds, create a code-signing
certificate, set it to *Always Trust for code signing* in Keychain Access and build with `SIGN_ID="<certificate name>"`.
Don't use a self-signed certificate for public releases: Macs that don't trust it won't apply Screen Recording permission.

Optional SDKs (not included in this repository):
- [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/): accept its license yourself. `make-dmg.sh` bundles
  the installed runtime and stops if it is older than 6.4.
- Blackmagic DeckLink SDK: see `ThirdParty/DeckLinkSDK/README.md`
- CEF for the web browser input: `scripts/fetch-cef.sh`

Public releases do not bundle the OMT libraries; users install them themselves (see **Extra installs**).


## Remote control & security

Remote control is **off by default**. Enable it in **Settings › Web server** if you use Companion, Stream Deck or the web remote. When enabled, use its security settings to limit HTTP 8088 / TCP 8099:
- Network / this Mac only
- IP allow list
- Web/HTTP password
- **Links only**: other devices reach only the key-protected Talent Cue, Video Cue and Audio Mixer links, plus tally. Companion, Stream Deck and the web remote from another device require **Devices on the network**.
- Each web page has its own on/off switch; **New link** makes a new key and the old link stops working.
- Optional: with a password set, restrict TCP 8099 to this Mac and the listed IPs. On by default for new setups (3.0.3); setups that already used a password stay as they were, so an existing Companion on another Mac keeps working.

Commands that other websites send through a browser are blocked, and since 3.0.2 so are commands typed into the browser's address bar or opened from a bookmark. If you use those, turn on **Settings › Web server › Allow commands from the browser address bar and bookmarks** (off by default). The web remote and Companion are not affected.

The one opt-in exception is **Web pages may connect (browser on this Mac, password required)**: a page open in a browser on this Mac (e.g. a webinar platform) can then send the password in the `X-HongMix-Key` header. Browsers on other devices can't, and after 5 wrong passwords web pages are blocked for a minute. Off by default.


## Feedback

Bugs, ideas, "this is awkward", "this saved my show": everything is welcome in **[Issues](https://github.com/HongMix/HongMix/issues)**. My e‑mail isn't published here to avoid spam.

## License & notices

- Third‑party components: [`docs/THIRD-PARTY-NOTICES.txt`](docs/THIRD-PARTY-NOTICES.txt)
- FFmpeg is built as **LGPL v3** (no GPL parts) and dynamically linked.
- NDI® is a registered trademark of Vizrt NDI AB. HongMix is not a product of NDI.
- DeckLink is a trademark of Blackmagic Design Pty Ltd.
- vMix is a trademark of StudioCoast Pty Ltd. HongMix is an independent project, made out of respect for vMix, and is not affiliated with or endorsed by StudioCoast. No vMix code or assets are used.
