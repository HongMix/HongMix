# HongMix changelog

Newest first. Download builds from [Releases](https://github.com/HongMix/HongMix/releases). Back to the [README](README.md) · [한국어](CHANGELOG.ko.md)

## 3.0.9 — Title cuts, plugins from the sub Mac

_2027-01-02_

**New**
- **No black frames when a title is cut to Program:** a full-screen title showed 2 to 4 black frames first. Now it does not, with nothing to set. Each title can also choose its way (H Title Editor › Animation › When Cut to Program).
  - **Animate over Previous Picture:** the title comes in over what was on Program (default, also for titles in older projects). A clip below it plays on until it is covered. Below a title that leaves part of the picture free, such as a lower third, the previous picture and its sound stay for as long as the title is on Program.
  - **Complete at Once:** the finished title from the first frame.
  - **Play In Animation:** the way up to 3.0.8. It starts from black.
- **Clip Studio on the sub Mac opens the main Mac's recording:** the running recording opens by itself from the shared folder, and the items you make go to the main Mac's Video Cue. It says when they are ready, or why not.
- **Choose the intercom's sound:** the input and output channels of an audio interface, speaking through a mixer bus, and the bus phones hear. Nothing changes until you choose.
- **The main Mac's plugins from the sub Mac's mixer:** plugin settings (as a list of values), the plugin manager and a separate Audio Matrix window. The main Mac needs 3.0.9 too.

Clip Studio on the sub Mac and the intercom choices come from @otiumvisuals (Niels), PRs #165 and #166. Thank you!

**Fixed**
- **Stinger right after a cut:** pressed within 0.1 seconds of a cut to an input with sound, the stinger played but Program did not change. It now brings the Preview input (also in 3.0.8).
- **Mac Link:** messages from the main Mac appear in the sub Mac's language.
- **Companion module 0.9.1:** the words on the ready-made keys (INTERCOM, DIRECTORS, CAPTIONS) are no longer broken, and intercom keys show OFFLINE instead of `$NA` while there are no numbers. The keys that open Macro Panel and Intercom work again, and there are new ones for Clip Studio, Telestrator and Mac Link.
- **English screens:** the Redo button in the title editor was labeled Relaunch.
- **Video Cue over Mac Link:** when the main Mac's picture stops, the window says so after 0.3 seconds. It used to look live for more than a second.

**Good to know**
- A lower third brought to Program with a mix or a stinger still goes over black, as before. Cut to it, or use it as an overlay.
- On the sub Mac a plugin shows a list of values, not its maker's own window.

## 3.0.8 — Mac Link, Clip Studio and Telestrator

_2027-01-01_

**New**
- **Mac Link** (⋯ Tools › Mac Link…): two Macs, each running the full HongMix, joined by a PIN over an encrypted link. For Replay, Audio Mixer, Teleprompter, Talent Cue and Video Cue, the sub Mac chooses This Mac (default) or the main Mac, also at the top of each window. Cutting, streaming and recording stay on each Mac. When the link drops the window says so; it never switches by itself and clicks are not queued. Off by default. The pairing idea comes from pull request #162 by @otiumvisuals (Niels).
- **Replay on two Macs:** choose which Mac records. See the main Mac's Replay as one picture (OMT or NDI), get its cameras, or record on the sub Mac and send it back as live picture, copied clip files or a shared folder.
- **Clip Studio:** scrub the recording while it runs, mark moments, export clips (as recorded or 9:16) and markers for an editor, and hand clips to Video Cue.
- **Telestrator:** a presenter plays clips and draws on them from a tablet; it shows as an input. A project with a Telestrator input does not open in 3.0.7 or older.
- **Video Cue:** optional controls under the Preview and Output monitors (off by default), items with their own start setting, and more.
- **MultiView:** a Replay layout, decks A·B large with CAM 1–4.

Clip Studio, Telestrator, the transport bar and the Video Cue additions come from pull requests #160, #161 and #163 by @otiumvisuals (Niels), and so does the pairing idea behind Mac Link (#162). Thank you.

**Fixed**
- In the rare case that the app starts without its window, it now opens the window by itself after a few seconds. Without the window, streaming, recording and remote control did not start either.
- **An OMT input without sound** could show a picture twice now and then and skip the next one. It now keeps two pictures in reserve, like NDI.
- **An OMT output with a long name** showed up on other computers but never connected (Korean names reach the limit sooner). It is now shortened to fit, and the output settings tell you the name others see.
- In English on a Korean Mac, times and scheduled days no longer show AM/PM or weekdays in Korean.
- The Record box could lay itself out unsteadily when nothing was recording.
- The notice for a newer version was hidden while the “Updated to …” bar was open. Both now show.
- With HongMix in Korean, a Clock input added by the API or Companion no longer changes its name when the project is opened again.

**Good to know about Mac Link**
- Install the same version on both Macs. Messages from the main Mac appear in its language. The sub Mac's mixer has no plugin windows, and Video Cue there has no listening on headphones. TAKE clip and GO operated from the sub Mac can change what is on air on the main Mac.

**Not tested yet**
- Mac Link between two physical Macs (tested between a Mac and a macOS virtual machine on it) and DeckLink (SDI) for the Replay return.

[Mac Link](docs/manual/en/22-mac-link.md) · [Clip Studio](docs/manual/en/10-replay-captions.md) · [Telestrator and Video Cue](docs/manual/en/03-inputs.md)

## 3.0.7 — Phone intercom, recording pause, OMT, Status Light and Show Lock

_2026-12-31_

**New**
- **Intercom on Phones** (Tools › Intercom): join with a link or QR code, no app. Talk and call, see tally and the Program picture, with quality and data-per-phone choices. ATEM and TSL tally is read-only. Connects across networks. Needs the internet and relies on free public services (GitHub Pages, VDO.Ninja, and Cloudflare as a second way). Companion buttons included.
- **Recording pause:** pause normal recordings and input recordings (MultiCorder), then continue into the same file with no gap.
- **OMT output:** OMT is now an external output. The OMT libraries are a separate install.
- **Status Light:** one light in the top bar says how streams, recordings, sound, inputs and the Mac are doing, and what to do.
- **Show Lock:** stopping, closing inputs, settings, quitting and the like need a 2-second hold. It holds this Mac's mouse and keyboard only.
- **Demo projects:** four new shows, News, Talk Show, Sports and Concert.

**Changed**
- Resizing the main window is smoother with many inputs.
- AI background removal gives a cleaner outline around people.

**Fixed**
- In web browser inputs running on the fallback (WebKit) engine, sound a page makes itself did not reach the mixer.
- A very short piece of sound was missing from the very end of a recording.
- Program could now and then skip a few pictures at the moment Replay recording started, most often with ProRes. ProRes also needs less of the graphics chip now.
- Files as inputs: a loop from Mark In could skip one or two pictures at every round with MKV and FLV files. With .ts files the picture stood still for up to a few seconds after a loop or a seek. The sound of MKV and FLV loops now fits to the sample. A seek to a part where only sound is left could, now and then, stay silent for as long as the seek had jumped over.
- Phone intercom: the picture on the phones goes on while the HongMix window is held up for a moment.
- After a crash of HongMix, the helper process for web pages could stay behind and keep using memory.
- After a crash, the setting that resumes streams, recordings and overlays did not bring anything back. Found and fixed by @otiumvisuals, thank you.
- WebKit web inputs: a repeating page sound that stops by itself is started again.

**Not tested yet**
- A real iPhone, a real change from Wi-Fi to mobile data during a call, Bluetooth earphones, real ATEM or TSL switchers, DeckLink, UltraStudio and HyperDeck hardware, OMT over a wired network and with other makers' products.

[Phone intercom](docs/manual/en/12-web-remote.md) · [Recording and OMT](docs/manual/en/09-outputs.md) · [Status Light and Show Lock](docs/manual/en/11-on-air-safety.md) · [Companion](docs/manual/en/13-external-control.md)

## 3.0.6 — Streams on a slow line, SRT and cameras

_2026-12-29_

**Changed**
- **Slow internet:** when the line gets slower than a stream's bitrate, a VBR stream now lowers its picture quality instead of skipping pictures, and raises it again slowly afterwards. HongMix never lowers the bitrate of a CBR stream and tells you when the line is too slow. Recordings and other streams stay as they are. In our tests an RTMP stream set to 12 Mbps VBR lost 0 pictures on a 6 Mbps line at 720p60 (at 1080p, some can be skipped at the moment the line gets slower); before, it lost about a third. Turn it off in Settings › Engine › Recording · outputs to keep VBR streams fixed too.
- **SRT** streams work the same way. The picture can still break up for about a second when the line gets slower. UDP and streams delayed by more than 30 seconds keep their bitrate. If the line is too slow even for the lowest quality, HongMix now says so. Before, it showed nothing while the picture broke up at the other end.
- **STREAM button:** it blinks orange and says “Slow internet” when the internet is slower than the bitrate, or “Disconnected” when the connection is lost. A normal stream stays red.
- **Cameras and capture cards:** pictures that arrive unevenly over USB are now shown in order. The picture can be one frame later. This is worked out by calculation, not yet measured with a real camera. If you turned “Input frame sync” off yourself, it stays off.
- **Mac appearance:** when the Mac changes between light and dark, 1–4 pictures on air can come late. HongMix's windows now always stay dark, and if the Mac is set to Auto, the **Pre-flight Check** and Settings › Engine tell you, with the reason.

**Fixed**
- **Stream bitrate:** RTMP and SRT streams used only 60–70 % of the bitrate you set. With a lot of motion they now use all of it, so a stream can take more data than before. For a second after a sudden change of picture it can go above the setting, so leave some room on your line.
- **CBR over SRT:** receivers that follow the stream’s own clock, such as VLC, no longer throw pictures away when the picture suddenly gets busy. In our 40-second test VLC threw away 153 pictures before and 7 now, the same as with VBR. CBR streams over SRT and UDP are no longer filled up with empty data. If your equipment needs a constant data rate, test it first.
- **SRT in:** a picture no longer stands for one frame too long now and then when the sender sends its sound in lumps.
- **Internet that stops for a moment:** streams and recordings with the same settings share one encoder. When the internet stood still for about 2 seconds, that stream opened an encoder of its own and kept it until the end of the show. On a Mac with many outputs, another recording could then lose pictures. Now a stop of a few seconds is waited out and the stream goes on. After about 5 seconds it reconnects and shares the encoder again. On a line that stays slow, a stream still gets its own encoder, as before.
- **When the Mac is busy for a moment:** a picture that is drawn late now uses the input picture that belongs to that moment, so recordings and streams hold a picture less often.
- **External disks:** the controls no longer freeze when Replay starts recording while macOS is asking for access to the disk.
- **Web pages from a file:** the controls no longer freeze while macOS is asking for access to the page's folder (Desktop, Documents, an external disk).
- The connected time of a stream no longer starts again at 0 when a warning appears.

**For experts**
- A stream with a custom address (`srt://…`) and SRT inputs take more of SRT's own options: `inputbw`, `mininputbw`, `oheadbw`, `snddropdelay`, `rcvlatency`, `peerlatency`, `lossmaxttl`, `fc`, `sndbuf`, `rcvbuf`, `iptos`, `ipttl`.

## 3.0.5 — Stability, titles and sound

_2026-12-27_

**Before you update**
- **DeckLink and UltraStudio** support was missing from the 3.0.1 to 3.0.4 downloads because of a packaging mistake on our side. It is back. We do not have one of these devices, so this part has **not been tested with real hardware yet**: please try it before you rely on it in a live show, and tell us how it goes ([issue](https://github.com/HongMix/HongMix/issues/159)). If you do not use a Blackmagic device, nothing changes for you.
- Shortcuts that start or stop recording and streaming, or cut to black, now ask first. Turn this off in Settings › General.
- Shortcuts saved on Space, Return, the arrow keys or F1–F12 never worked before. They do now, so check for old ones you forgot. A tool window in front that uses such a key itself, like Replay or Teleprompter, still gets it first.
- Replay with auto-delete **off** now stops at its maximum size. Before, it deleted the oldest footage.
- A replaced DeckLink card must be chosen again, even one of the same model.
- Streams that send the same picture with the **same settings** are now encoded once, and so are recordings. In our test (3 streams, 2 recordings) the estimated encoder load fell from 99% to 33%. If the encoder has a problem, all the outputs that share it can break up for a moment. You can turn this off in Settings › Engine › Recording · outputs.
- Replay in HEVC together with many outputs can overload the encoder. ProRes Proxy leaves more room.
- Clips in 4K that loop use more memory, for a clean loop point.

**Fixed: picture**
- USB cameras no longer stay black after you change the project or a camera's format, also with two cameras of the same model. A camera without a picture says so and is opened again.
- Recordings and Delay no longer hold or lose pictures when the disk is slow for a moment.
- Clips start, loop, seek and end cleanly: 4K files, long still pictures, variable frame rate, Mark In and Out, Restart near the end.
- Opening many inputs at once no longer freezes HongMix.
- CUT to an input that does not exist is refused, with a message.
- When a camera stands in for another one and works, plugging the original in again no longer changes the picture on air.
- If pictures from a camera arrive unevenly, “Input frame sync” in Settings › Engine can show them in order. It is off by default.

**Fixed: sound**
- **SRT, RTMP and other network sources**: sound plays together with its picture. In our test it was about 0.06 s late before.
- 44.1 kHz files stay in sync however long they play.
- The short gap in the sound at the first CUT to a 23.976, 24 or 25 fps clip is gone.
- No more clicks when an equalizer, a compressor or Fade to Black moves.
- Guests hear microphones that are routed to buses.

**Fixed: titles and captions**
- Titles, tickers and countdowns move evenly at 59.94 and 60.
- vMix GT titles: timing per field, tickers, tables and In and Out animations are closer to vMix.
- A title that is taken out while it is still coming in turns round smoothly.
- Data sources: changed columns, empty tables and time cells from Excel are handled correctly. Time cells now follow the format of the cell.
- A changed ticker text waits until the running text has gone out. An option applies it at once.
- Closed captions recover by themselves, and caption files are complete.

**Fixed: control**
- While you type, shortcut letters go to the text field. To give letters and digits to the tool window in front as well, turn on “Keys of the tool window in front come first” in the Shortcuts window.
- HyperDeck, camera control and Video Cue API calls that name an input HongMix does not know are refused instead of acting on the first device.
- **Companion module 0.7.2**: it reconnects by itself, and input numbers follow the project. You need to install the new module for both.
- Changing a live output from Delay to the live picture asks first.
- The web remote and the API no longer stall now and then for 5 to 20 seconds when used from another computer.
- HongMix quits even when a disk or a camera does not respond. If a project is not saved yet, it asks before quitting.
- HongMix warns you at the top right of the main window when the Mac runs short of memory.
- NDI: choose the connection type (automatic, or TCP only) in Settings › Network. It applies the next time HongMix opens.

**Known limits**
- Not tested with real devices in this version: DeckLink and UltraStudio, HyperDeck, Videohub, X-Touch, PTZ cameras and camera control.
- A USB camera that hangs can hold up the other USB cameras for up to 10 seconds. Unplug it and plug it in again.

## 3.0.4 — Update with one button

_2026-12-25_

**Before you update**
- Install 3.0.4 by hand once. From then on HongMix can update itself.
- macOS may ask again for Screen Recording, Camera and Microphone after an update.

**New**
- **Update Now**: press it at the top of the Pre-show Check. HongMix downloads and checks the new version while you work; **Install and Restart** brings your project back in the new version.
  - Nothing is downloaded or installed while recording, streaming or recording Replay.
  - If the new version does not start, the previous version and its settings come back by themselves.
  - **Go Back** returns to the previous version (also in Settings › About).
  - Only files signed by the HongMix maintainer are installed.

**Fixed**
- Right after launch, the Pre-show Check could say "up to date" from an earlier check although a new version was out. It now asks GitHub when the window opens, and the notice is at the top.

## 3.0.3 — New Replay window, a sound for every camera

_2026-12-25_

**New**
- **Replay window**: bigger camera pictures, and every clip shows its first frame, IN, OUT and length. Transport and mark buttons share one row.
- **Sound per camera**: choose what is recorded with each CAM: its own sound (default), another input, Master, bus A–G, or none.
- **Edit saved clips**: change a clip's name, IN and OUT after you save it.
- **Pin tools to the bottom bar**: press **Pin** next to a tool in Turn On Features (⌘N).
- API and Companion module 0.7.1: `ReplayTrimIn`, `ReplayTrimOut`, `ReplaySetEventName`, `ReplayCameraSound`. Module 0.7.0 keeps working.

**Fixed**
- A Web Browser input added after HongMix had started opened in WebKit instead of Chromium: its sound was missing from the mixer and macOS showed the screen recording indicator.
- Hardened external control and the web pages. Please update to 3.0.3.
- With a password set, new setups accept TCP 8099 only from this Mac and the allowed IPs. Existing setups keep what they had.

## 3.0.2 — Delay, closed captions, Encoding Test

_2026-12-24_

**Before you update**
- Recordings can be up to about 1.4 times larger: they now reach the bitrate you set.
- Replay keeps 30 GB free on its disk instead of 5 GB, in existing projects too.
- After a program format change, the next Replay recording deletes the old footage and events without asking.
- Companion on the same Mac needs HongMix module 0.7.0.
- Commands from the browser's address bar or a bookmark are blocked by default.
- Don't open a project that uses Delay in 3.0.1: the live picture goes out.

**New**
- **Delay in Replay**: Replay channels A and B can each go out seconds, minutes or hours late, through the same Replay A / B inputs.
  - Hold, −10 s / +10 s, LIVE (asks first when the channel is on air) and Lock.
  - Monitor tab with both channels, and **Apply the same delay to both**.
  - Auto-delete never touches footage that still has to go out.
  - An output with a Delay channel and Master sound sends the delayed picture's own sound.
  - A Delay input that is set on an output can't be closed.
  - API and Companion actions and state.
  - Thanks to Doug at PokerGO, a very close colleague of mine. Delay (sending a picture out a set time late) was built from an idea that came from Doug.
- **CAM 1–4 buttons per channel** under each Replay picture, in Replay mode too.
- **Closed captions (CEA-608)** in H.264 streams and recordings, set for each output, off by default (#143, basvcds).
- **Encoding Test**: measures in about 40 seconds how much video this Mac can encode. Runs once by itself the first time you open 3.0.2.
- **A question before it is too much**: when a recording, stream, MultiCorder or Replay you click would pass 100%. Shortcuts, the API and Companion start right away.
- **Frames lost** and **REC STOPPED** notices in the top bar, with the reason when it is known and **Record to Another Folder**.
- **Virtual PTZ in PTZ Control**: joystick, zoom fader, Speed and Smooth (saved with the input), presets 1–8, W A S D · Q E keys (#150, angeloruggieri).
- **Macro Panel**: a page of buttons you make yourself (Window › Macro Panel): several actions per button for press, hold and release, tally lamps, live values, up to 50 pages. The ready-made REC and STREAM buttons stop only when held for half a second; pressing from another device is off until you allow it (#158, otiumvisuals).
- **Back, Forward and Refresh** in the title bar of Preview and Program for Web Browser inputs. Never in the picture you send.
- **Tool buttons on the bottom bar** (option, off): **⋯ Tools › Show used tools on the bottom bar** (#147, otiumvisuals).
- **X-Touch over the network**: Settings › MIDI › How to connect over the network (#148, otiumvisuals).
- **Remote Guests**: Return feed: hardware H.264 (experimental), off by default. If it keeps stopping, that call goes back to the standard feed by itself (#144, otiumvisuals).
- **First launch**: the start window points to Turn On Features…. Option (off): Settings › General › Open Turn On Features after [New] (#142, otiumvisuals).
- **Input frame sync** for capture cards and cameras (option): Settings › Engine. Up to 1 frame of delay.

**Changed**
- **Recording quality**: a 1080p recording set to 20 Mb/s measured 14.2 Mb/s before and 20.2 Mb/s now. H.264 and HEVC recordings and MultiCorder; streams and Replay are unchanged.
- **New defaults**: a recording you add is H.264 + MP4, MultiCorder in a new project is HEVC + MP4. Existing projects keep their settings.
- **Replay disk space**: Replay settings › Storage › Space to Keep Free, 5 to 100 GB. With too little room at the start, it keeps 5 GB free that time and tells you.
- **Replay records up to 1080p**: a 4K program is scaled down for Replay and back up on Program.
- **Quit asks more often**: also for monitor and LED wall outputs, Remote Studio and Replay footage. Return and Space mean Cancel.
- **MultiLayout "Animate when going on air"** also works through a virtual copy or a set that contains the camera (#145, otiumvisuals).
- **Clocks**: a simpler timer behind the ticking clocks. CPU use measured the same in our project (#146, otiumvisuals).
- **HongMix Companion module 0.7.0**: Delay, alerts, captions and Virtual PTZ controls. Needs Companion 5.1 or later.

**Fixed: on air**
- Window capture sent the Mac's whole screen when its window was gone. A screen input whose monitor is gone no longer sends another screen either: choose the monitor again in the input's settings.
- HongMix could quit when a List item was deleted just before the next file, on a cut-off emoji in JSON data, or when writing a log or caption file to a full disk.
- A List could stop moving to the next file after Next or Previous in the last 5 seconds, or with a very short file.
- A dead RTMP connection still showed as live and did not reconnect for minutes.
- Opening another project froze monitor and LED wall outputs on the old picture.
- Tally of the camera coming in stayed green during a transition. It now turns red when the transition starts.
- "Move to preset when put in Preview" also moved PTZ cameras on an overlay or coming in with a transition.
- A clip that left with a stinger kept playing off screen.
- T-bar in the web remote: a small slip back at the end sent the previous picture out again.
- Many video clips playing at once could freeze and not come back (#152, reported by otiumvisuals).
- Live inputs with sound (SRT, NDI, RTMP) repeated and skipped pictures.
- Right after connecting, SRT skipped pictures for several seconds and its sound was late.
- Clips with sound only (WAV, MP3, M4A) skipped 12 ms again and again.
- Some capture cards on automatic opened at 20 frames instead of 60 in a 59.94 project.
- Browser inputs running in WebKit dropped to about 1 frame per second while HongMix was hidden.

**Fixed: recordings and streams**
- A stream or recording at a different size than Program could cost Program a frame.
- Frames were lost when several recordings and streams ran together, more so when Replay was started first.
- With an iPad as a second screen (Sidecar), recordings and Replay now lose far fewer frames. The problem is not completely gone: use a wired monitor while you record or stream.
- Past the Mac's limit, the main program recording is protected first, then streams and a Delay, then Replay, then other recordings.
- 4K59.94 H.264 lost frames even with a single recording.
- 1080p recordings now wait up to 5 seconds for a stalled disk.
- ProRes recordings had almost no sound in Apple apps. H.264 MOV sound was about 44 ms early there.
- MultiCorder closes a file only after its last picture has been handed over (#151, #156, otiumvisuals).
- MultiCorder: when an input's sound started later, the sound in its file ran ahead of the picture.

**Fixed: Replay**
- The last 1 to 3 pictures of a clip were not shown.
- The picture could jump once when a Delay began, and its sound could stay one frame late after the delay was changed.
- A picture could repeat and the next one be skipped, and the sound was about 130 ms late.
- The picture stood still for a moment when Replay reached its size limit.
- Channels A and B went back to camera 1 after Replay recording was stopped and started.
- Sound could keep repeating after Replay was stopped.
- When Replay stops storing a camera, it now says so on screen.
- After a camera change during a clip TAKE, a later clip could end by going back to the old camera.
- Changing the storage folder while recording counted the free space of the new disk.

**Fixed: everything else**
- SRT at a high bitrate could arrive without sound.
- SRT without sound repeated and skipped pictures.
- NDI without sound could judder slightly.
- With the interface zoomed (for example 80%), clicks inside input tiles did nothing (#149, otiumvisuals).
- Monitor names were cut off in the Outputs window, and the word Position was broken up in the AR follow window.
- Companion: ON TAKE / APPLY keys did not light up, and CAPTIONS CLEAR could not be pressed (module 0.7.0).
- Companion: the ready-made Video Cue keys and PTZ Track did nothing in Companion 5. Keys placed before are repaired when the module updates (module 0.7.0).
- Video Cue: GO on a cue that can't play reported success to the API and Companion. It now says why, and PANIC stays on.
- A narrow Preview cut the words in its title bar. The buttons now show icons only when there is no room.
- Holding down a cut or transition key runs it only once. The same goes for overlay, FTB, Play/Pause, start/stop and fullscreen keys.
- Triggers ran twice when a clip with sound went to Program.
- A HyperDeck that was recording stopped when its input left Program.
- An NDI input could stay marked as lost after a short error.
- Reading a large List file without sound ahead of time used too much memory.
- A project saved under a new name offered the old name at the next save.
- After opening another project, Undo could bring back an input from the old one.
- Autosave tries again after a failure.
- Opening a second HongMix stopped the Backstage of the first.
- A running output can't be removed from the output list. Stop it first.
- Bulk from Script: the design list covered the window's title and buttons.
- Virtual PTZ presets 9 and up show in PTZ Control.
- General maintenance and hardening. Reports #153 and #154 by otiumvisuals.

**API and development**
- New functions: `ReplayDelayMode`, `ReplayDelaySet`, `ReplayDelayBoth`, `ReplayDelayLive`, `ReplayDelayHold`, `ReplayDelayNudge`, `ReplayDelayLock`, `VirtualPTZJoystickSpeed`, `VirtualPTZSmooth`.
- New state: `replayDelay` in `/api/state`; `<hmReplayDelay>`, `<encoderLoss>` and `<hmRecordingStop>` in the XML.
- Scripts on this Mac that send commands over HTTP should add the header `X-HongMix-Local: 1`. Without it they follow the rules for another device. TCP is unchanged.
- When another device changes the stream address to a different server, the saved stream key is cleared. Send `StreamingSetURL` first, then `StreamingSetKey`.
- Network inputs added through the API are named with a short address, not the full URL.
- `tests/titlemedia` compiles again (#157, otiumvisuals).

## 3.0.1 — Demo project, Find Path, stability

_Released 2026-12-17_

**New**
- **H Titles**: drop a PSD, AI, Lottie or AE file and get a broadcast title, with an import report. Also: caption corrections, **Virtual PTZ joystick**, **recent projects** and **Restore a previous session** (3 automatic backups) on the start window, an optional **update badge** in the top bar.
- **Turn On Features (⌘N)**: turn on only the features you use and open them right away (41 features, search, on-air badge). Locked while on air.
- **[New] button** at the top left (File › New Project… does the same). **New Project has no shortcut** (⌘N is Turn On Features). It always asks first: Return = Cancel, so nothing is erased by accident.
- **Non-modal confirmations**: the New question and every "outputs are running" question (open a project, restore a session, back from a demo, stop recording or stream, apply data to an on-air title) no longer stop anything while they wait. The API, Companion, tally and rendering keep running. Space and Return both answer Cancel, and a late answer does nothing if another project was opened meanwhile.
- **Demo project** (Help › Try a Demo Project…): pick Interview, Performance or Basic (offline) and the switcher fills up with no cameras. It won't start while on air or recording, and it opens with every output off. **Back to My Project** brings your project back as it was.
- **Data Sources › Find Path**: pick a table from a tree (JSON, XML, RSS, Atom) or a sheet list (Excel) and see its rows × columns and a preview.
- **Choose File… and drag and drop** take CSV, TSV, Excel, JSON, XML, RSS and Atom, and set the format for you.
- **Google Sheets**: fixed HTTP 400 on sheets other than the first tab. A Tab menu was added, and when a sheet can't be read the error says why.
- **Default input names follow the language** (names you typed stay as they are).

**Changed**
- **HongMix's own words everywhere**: screens, the manual and the Companion module now describe HongMix's own API and the **HongMix Companion module** (hongmix-switcher 0.6.1) instead of vMix. Function names, ports 8088/8099 and existing Companion and Stream Deck buttons work as before.
- **H Titles**: the title tools are named **H Title Desk** and **H Title Editor**. API and Companion action ids are unchanged.
- Window shortcuts (Video Cue Space/Esc, MultiLayouts, H Title Desk keys) now find their window by id, so they keep working in any language.

**Fixed**
- A disk that stops answering (a sleeping NAS or USB disk, a macOS folder-access question) could freeze the whole app for minutes (seen in a 3.0.0 soak: Video Cue stills read on the main thread). File checks and reads now run beside the main thread with a short bounded wait; a file input stuck at "opening" for 10 s says so; the hang watchdog records whether the outputs kept running.
- The app quit when another project was opened with H Title Desk open (3.0.0).
- A 1–2 s freeze going from slow motion back to 1×; 0.25× logged as a frozen clip.
- Changing a data source's path, header or rows ↔ columns while it was loading was ignored.
- A JSON or XML file nested thousands deep could crash the app.
- After the demo, a new project kept recording Replay into the demo folder.
- The menu bar and open window titles kept the old language after a switch. The English Title Desk filter now says On Air.
- VoiceOver names the ± arrows of number fields.

**Development**
- Regression scripts: `scripts/regress/dummy.py` (261 format and feature checks), `t301.py`, `uiaudit.py` (dead buttons and menus), `shoot301.py` (full-size shots). The Browser test page lives in `scripts/regress/web`.
- New test functions (this Mac only): `SnapshotMultiView`, `MainWindowSize`, `DemoStart` / `DemoReturn`, `SetLanguage`, `DataSource*`, `TitleDump`, `TestDump`, `ProjectSaveTo` / `ProjectOpenFrom`, `CaptionCorrect`, `UIAudit`.

## 3.0.0 — ME 2, CCU, Virtual PTZ, data titles, GT import

_Released 2026-12-15 · includes everything from the unreleased 2.9.6_

**Big new features**
- **ME 2 and Master Overlays** (off by default): a second mix/effects bank. Settings › ME 2 in three steps, the ME 2 window (⌥⌘2), an ME 2 multiview, tally (red, yellow or off), MIDI / X-Touch. Rendered only when something shows it. (PR #123)
- **Virtual PTZ**: several inputs cut out of one camera picture (Tools › Virtual PTZ). Drag the box, follow a person A–D without zooming, presets 1–8, overview, ISO recording. The source is decoded once.
- **Data-driven titles**: link a title field to a Data Source, step rows, freeze while on air, keep the last value, stale warning; Title Desk data row.
- **Import vMix GT titles** (experimental): `.gtzip` to a title template with an import report.
- **CCU v7**: one-camera RCP panel, camera wall, HongMix Correction tab, Blackmagic (REST / ATEM), VISCA (Sony FR7 / BRC paint), Panasonic AW and Canon PTZ (experimental). The scroll wheel never changes values.
- **RTMPS** (#124): the server certificate is verified (switch per output), addresses are cleaned up, errors name the cause. `StreamingSetVerifyTLS`.
- **Lip sync for NDI / OMT / SRT inputs** (on): the picture waits for the 120 ms sound buffer.
- **OMT** input explains how to install its libraries, with a link to the manual (OMT is still not bundled).
- **Lighter**: no per-frame arrays in the render loop and monitor tick; 15-minute load × 3 passes with UI stalls 362–436 ms (2.9.5: 439–705 ms).

**New tools**
- **Title Desk** (⋯ Tools or Tools › Title Desk): every title as a thumbnail in a gallery, one section per title input, and a desk with PREVIEW (next) and PROGRAM. Typed text goes on air only with TAKE. Keys while it is in front: **F1 TAKE / F2 OUT / F3 NEXT** (option, on), Space, Esc (twice = cut, ⇧Esc all out), number + Return jumps to a page, **⌘Return UPDATE** fixes the text on air without out and in. Data rows, hold timer, out on next cut, export/import, `TitleDesk*` API. (PR #126, otiumvisuals)
- **Camera Control (CCU)** (⋯ Tools or Tools › Camera Control): a camera wall with tally and a panel for iris, gain, shutter and white balance, plus HongMix Correction. PTZ moves cameras; Camera Control sets how their picture looks. VISCA works now; other camera types are saved for a later version. (PR #127, otiumvisuals)
- **Audio Player** (Tools › Audio Player): playlists, shuffle, repeat, crossfade, its own mixer channel. **A new Audio Player channel starts at −∞: raise its fader.** Nothing plays when a project opens. (PR #133, otiumvisuals)
- **AR follow**: a graphic sticks next to a person, horse or car (tile right-click › AR: follow with a graphic…). It tracks only while the camera is on Preview or Program. Experimental. (PR #125, otiumvisuals)
- **Companion module 0.6.0**: feedback pushed live from HongMix, one action per API function, a "Dangerous on air" tick for functions that can disturb the show, and preset pages for ME 2 (32 buttons), CCU, Virtual PTZ and Data. Experimental.

**Switching, replay and outputs**
- Replay → Program: Cut, Mix, Wipe or Stinger 1–4, going in and coming back (default Cut, as before); the replay starts as it goes out, and your own CUT / AUTO is never cancelled by it. (#132)
- NDI outputs each get their own name; a name clash is refused with a note, and an old project with duplicate names still opens. (#128)
- Option: show each output's source in the External Outputs list (Settings › Appearance, off). (#129)
- Option: new Teleprompter inputs start as Never on air (Settings › General › Safety, off). (#134)
- NDI inputs: **Reconnect NDI** in the tile's right-click menu (asks first when on air) and the `NDIReconnect` API.

**Audio**
- Option: the audio key mutes one bus only, or Master only (Settings › General › Safety, off). POST / PRE labels on bus sends. (PR #131)
- A click on a fader's dB scale selects the strip instead of moving the fader. (#130)
- Statistics splits audio underruns into "ring starved" and "source silent". **Fill short audio gaps** is on; the **adaptive audio buffer for NDI and SRT** is an option (off, never more than one frame).

**Main window and smoothness**
- Bottom bar: the Audio Mixer toggle and the ⋯ Tools menu sit at the right end.
- Input tiles redraw far less: not on every cut or input change, light tiles until the pointer is over them, the stats chips update on their own (`statsChipsIsolated`, on), pre-rendered key faces.
- Terminal options for testing, off: `tileMetalGrid`, `tileLayerThumbs`, `tileGridEager`.
- Settings › Engine shows a hint when the display's refresh rate doesn't fit the project frame rate.

**Engine options (off, experimental)**
- Receive NDI as UYVY: half the memory and copying per NDI input.
- Chromium in a separate process (HongMix Web Host): Chromium can no longer change the whole app's memory handling next to NDI.

**Help**
- Manual (KO/EN): a how-to section for every 3.0.0 feature, with screenshots. Camera Control and Audio Player show a short hint when there is nothing to show yet.

**Fixes**
- API `CloseWindow` with "Video Call" reaches the Remote Guests window again.
- "탤리" spelling in Korean everywhere.

## 2.9.5 — stability, Companion API, audio on its own clock

_Released 2026-12-13_

**New**
- **Audio on its own clock** (Settings › Engine, off by default, experimental, applies after a restart). The audio mix runs every 10 ms on its own real-time thread, apart from the video render, so output sound keeps going when the video render stalls briefly. File lip sync, Video Cue, captions, FTB, mix-minus and the A/V sync measure's test beep all run on that clock. Replay and MultiCorder ISO take their sound from it through lock-free rings and may be about 10–20 ms late. Off = exactly as before.
- The update check asks GitHub on every launch and on Pre-show "Check again" (was once a day).
- With no internet the update check says "No internet connection — can't check for updates" (Pre-show check, Settings › About) instead of "couldn't check", and checks once more when the connection comes back (never on air).
- **Bottom bar, tidier**: PTZ, Talent Cue, Video Cue, MultiLayouts and Remote Guests moved from their own buttons into the bottom bar's **⋯ Tools** menu; the Statistics button is now at the far left; the orange status text at the right end is gone.
- **Camera color match, safer** — it never pushes big changes on its own: lift ±0.05, gamma 0.8–1.25, temperature ±40; an uncertain fit matches white balance and gain only, at reduced strength ("Scenes differ: matched white balance and gain only", with a menu to switch to chart or skin tones); "Already close — no change needed" under ΔE 3. It analyzes about one second of frames and first checks the pictures like a broadcast engineer: clipping, crushed blacks, exposure gap, log footage, legal/full range, color cast and mixed light, flicker, framing, chart and face found. The vectorscope shows the skin-tone line.
- **State API for Companion and your own tools**: `GET /api/state` and TCP `STATE` (everything in `/companion.json` plus input keys, levels in dBFS, outputs and their errors, buses, HyperDeck/Videohub, transitions, stingers); `SUBSCRIBE STATE` and `ws://…:8088/api/ws` push only what changed (at most 15 times a second, levels 10); `GET /api/info` / TCP `HELLO` say what this version supports (API version "1"). Same sign-in as before. `docs/api/functions.json` now types every function (parameters, category, state paths, safe), checked against the code by a test. `/companion.json` and the vMix XML are unchanged.

**Performance**
- **One GPU wait** (Settings › Engine › Advanced, off by default, experimental): Program, Preview, buses 2–4, fullscreen and displays wait for the GPU once per frame instead of once per pass, with the mixer's passes chained on the GPU. Off keeps the 2.9.4 timing, which kept NDI loopback audio steadier in testing. Applies after restarting the app.
- A stinger that ducks Program no longer copies the audio weights every frame.
- Input tiles scrolled out of sight stop drawing and stop making thumbnails (checked on every scroll step, not only on resize) and show their last picture at once when they come back; HyperDeck status no longer redraws every tile. New option, off by default: Settings › General › **Pause thumbnails while scrolling**.
- Less work on the main thread: output rotation and scaling no longer hold the output's lock (routing and stats never wait on the GPU); the chroma-key preview, incident snapshots, Talent Cue's live file, browser-window snapshots, the DeckLink device list and the Chrome keep-drawing check all run off it; the replay system timecode redraws at most 25 times a second; PTZ keep-alive timers run only while a joystick or rocker is held; LUT and key caches no longer build strings every frame.

**Fixes**
- **Stability: built-in Chromium only when needed** (Settings › Engine "Always prepare Chromium", off by default). Loading Chromium switches the whole app's memory allocator to Chromium's, and under heavy NDI load 2.9.4 could stop with an out-of-memory error inside it. Chromium is now prepared at launch only when the last session has a Chromium browser input; otherwise browser inputs show in Safari/WebKit until the next launch (the input settings say so). Turn the option on for the old behavior.
- **Safe start after a crash loop**: when auto-recovery restarts HongMix twice within 30 s, NDI inputs connect one at a time, 1 s apart, and Incidents records a "Crash loop" entry.
- Streams (#124): a failed connection says why — the server refused the stream key (expired or single-use key, live not set up, e.g. Facebook Live Producer), secure connection (RTMPS) failed, server address not found, or server unreachable (port/firewall). FFmpeg's own words stay on the line below and on hover; the output list shows the whole message.
- Stopping a DeckLink output with scheduled playback no longer holds the window for about a second; DeckLink closes run off the main thread (also an input whose card is unplugged), and the next open waits for them.
- Browser inputs: a rare late frame when the page asked for work at the same moment as the idle pump; surfaces from an old Chromium frame pool are let go at once.
- Input frame sync (option) decides once per frame, so Program, Preview and MultiView always show the same frame.
- The audio matrix window, and the other tool windows when first opened, are exactly as tall as their content.

## 2.9.4 — Stinger 1–4, AUX and audio matrix, camera color match

_Released 2026-12-13_

**New**
- **Stinger 1–4.** Four stingers. The main window looks as before: the picker under the T-bar now chooses Stinger 1–4 by name (plus its media and cut point, as before) and STINGER runs the chosen one; ⌃⌥1–4 run each directly. Tools › Stinger Settings (⌥⌘S, opens on the chosen one): tabs 1–4 with name, media (codec, alpha), length, a 12-frame filmstrip with how much each frame covers, automatic cut point, sound and level, "program −10 dB during the stinger", and Play in Preview (not on air). API `Stinger1`–`Stinger4`, `SetStinger2`–`SetStinger4`, rundown actions. An older project's stinger stays Stinger 1. Stingers use ⌃⌥1–4 because ⌥1–4 already pick transitions 1–4.
- **Tool window look.** The AUX, audio matrix, color match and Stinger windows look like broadcast gear: dark panels, hardware-style keys that light when active, monospaced numbers, and one set of tally colors (red on air, green on / OK, amber selected / the source now, blue Pre).
- **AUX video matrix.** Tools › AUX Video Matrix (⌥⌘A), its own window: Output 2–4 × PGM / CLEAN / PVW / MV / inputs, the source going out in orange, outputs and monitors on each row, a lock (locked rows need a second press within 2 s), always on top.
- **Audio matrix.** Tools › Audio Matrix (⌥⌘U; ⌥⌘M is macOS Minimize All): click a cell to send, drag up/down for the send level (dB), ⌥-click for Pre (blue) / Post (green), editable bus names, bus meters, and which bus (or, for stream outputs, mix-minus) each output carries.
- **Camera color match.** Tools › Camera Color Match (⌥⌘C): a reference and cameras to match; by color chart, same scene or skin tones; live pictures with a before/after split; ΔE average and largest, a verdict, and a table of the values. It sets white balance (temperature / tint), gain, gamma, lift and saturation per RGB channel, fitted through the same color stage the renderer uses (faces: white balance, gain and saturation only). By default the change shows in Preview and the window first, then goes on air over one second; Original or ⌘Z puts it back; optional .cube LUT of the whole color stage. Under the pictures, scopes side by side (RGB parade, vectorscope or waveform): the reference, and the target with its original in grey and the match in color.
- **TCP 8099 warning.** With a password set, TCP 8099 (Companion's vMix module can't send one) is still open to the network: Settings › Network says so and offer "allow only the devices connected now" (a TCP-only list; the web remote's list stays as it is) or "this Mac only".

- **TCP sign-in and tokens.** Settings › Network › "Require password on TCP too" (off by default): TCP 8099 clients send `AUTH <password or token>` first, 5 wrong tries in a minute lock that device for a minute, and this Mac isn't exempt. TCP tokens with a scope: "Switch only" (cut, transitions, stingers, overlays, volume, mute, rundown next/previous) or "Full". Changes apply at once.
- **Settings › Engine.** Recording auto-restart into a new file after a disk write error (on by default; 2/5/10 s, up to 5 tries). DeckLink scheduled playback on the card's clock and DeckLink output/input recovery when the device is reconnected (both off, untested on hardware). Input frame sync (off) and what a Browser input does with popups (open in the same input, as before, or block).

**Safety and security**
- File audio queues at most 2 s ahead (a fast-decoding file can't fill memory) and a file's cover art isn't taken for video; a paused file still shows its cue frame; network inputs give up a stalled read after 15 s; quitting waits at most about 12 s for outputs to close.
- TCP 8099 closes a connection that sends an HTTP request (a web page can't use it), and the web remote's password has a per-device guess limit.
- Calls from other devices can't store actions that run later with this Mac's rights (schedules, MIDI learn, rundown items, cue lists, data sources from local files).
- A rundown action that moves the rundown (RundownNext …) runs after the item instead of being skipped.

**Fixes**
- Replay: a failed Clear or format change says so and keeps recording.
- The Incidents folder prune only touches HongMix's own incident folders.
- A huge Excel sheet is read up to 2 million cells.
- Talent Cue settings changed in Backstage are kept when the old file is read.

- A recording that fails no longer shows "Saved".
- Recording "delay dump" keeps the timeline continuous.
- Replay: closing and deleting the buffer runs off the main thread; a new recording uses its own folder while the old one is closing.
- A file seek asked for before the decoder opened is kept.
- Audio: safety-net skips and underruns are faded instead of clicking.

**Performance**
- DeckLink and NDI output copies run off the render thread.
- The render, output and browser locks are unfair locks (no priority inversion between the UI and the render thread), and the slow-tick breakdown no longer builds strings on the render thread.
- LUT and alpha-key pre-passes wait for the GPU once per frame instead of once per input.
- Browser inputs: one reusable pump timer (≤30 Hz when idle instead of 60 Hz plus a timer per request) and cached surface textures.
- NDI output no longer copies every frame on the render thread (about a third of its time with one NDI output); its send thread does.

## 2.9.3 — safety fixes

_Released 2026-12-13_

**Security**
- **Files from other devices:** API calls from another device (web remote, TCP, Companion) may only name files and folders in Movies, Pictures, Music, Desktop, Downloads or on an external disk. Documents, Library, hidden and system folders are refused, and stream inputs take only network addresses. Calls on this Mac are unchanged. `remoteAnyFilePath` (defaults) allows every folder as before.

**Stability**
- Replay no longer closes an encoder while a render is still writing into it (it waits, and leaves it open rather than risk a crash).
- Input Monitor windows no longer leave a listener behind when closed.
- Lip Sync Check no longer counts a paused input (frozen picture, silence) as usable talking time.
- A rundown item whose actions move the rundown (RundownNext …) no longer recurses until HongMix quits; those actions are skipped.
- A damaged Excel (.xlsx) data source can't crash HongMix.
- The Incidents folder keeps the newest 1000 incidents and none older than 60 days (it grew without end).
- Autosave writes off the main thread, so a big project or a slow disk no longer stutters the UI every 5 s.
- A recording that failed keeps showing its error after Stop instead of "Saved".
- Backstage no longer keeps its own copy of Talent Cue settings (it went stale after a takeover).
- Replay: Record pressed while Clear runs waits; changing the program format restarts replay recording in the new format; auto recovery brings replay recording back.
- A delayed recording keeps its last delayed seconds when it stops or starts a new file (they were dropped).

## 2.9.2 — smooth Lip Sync Check, crash and stall fixes

_Released 2026-12-13_

- **Curves glide.** Mouth open / Sound level scroll continuously instead of jumping every 0.25 s; new points slide in at the NOW line. The motion runs on Core Animation (the curve is redrawn only when new data arrives, and only while the window can be seen). Points sit on fixed 0.1 s slots and the scale eases, so the shape no longer shimmers. Analysis cost is unchanged (≤ 5 looks, ≤ 4 updates a second).
- **Steady result.** The big number is the median of the last 3 results, eased over about 1.2 s and rounded to 10 ms, with a rolling-digit change. Frames and Apply use the same number.
- **Live picture.** While checking, the preview shows the source at the program frame rate (the same zero-copy monitor as the input tiles) instead of a still 4 times a second. It stops drawing when the window is hidden or covered.
- **Boxes ease** to the new face/mouth position (0.15 s), drawn the right way up on the face and mouth. The "1 person talking" badge holds 0.5 s before switching.
- **Consistent "last value".** A judged result counts as current for 2 s, so one unjudgeable update no longer shows "last value · 0 s ago". When someone is talking but there isn't enough clear speech yet, the note says so.
- **Apply waits for a settled number**, so the value applied is the one shown.

**Stability**
- **Web Browser (Chromium) page sound closer to its picture.** Page audio now waits 50 ms (like file inputs) instead of the 120 ms meant for capture cards. While the page plays sound, its picture is also held back 80 ms so the two line up; silent pages (graphics) are not delayed. Measured with a flash-and-beep page: sound about 180 ms late → within ±35 ms (a file input: +9 ms), steady over 5 minutes.
- **Web Browser (Chromium) inputs recover by themselves** when the page process stops: the input shows "reloading (1/3)" and reloads after 1, 2 and 4 s. More than 3 stops in a minute: it stops retrying and asks you to restart the input.
- **Scheduler:** an action that removes scheduled actions (ScheduleRemove) no longer crashes the app.
- **Replay:** changing slots or stopping no longer closes an encoder while a frame may still be written to it (rare crash).
- **Recording:** the safety estimate reads disk free space in the background, so a stalled NAS/USB disk can't freeze the window.
- **HEVC split recording:** the 2nd and later files are tagged `hvc1` like the first, so QuickTime and Finder open them.
- **Pre-show check** stays responsive on slow Macs, and opens only after the Focus question has closed.
- **ToolViewer** opens without a 1 s freeze (tools appear one after another).
- **Live audio delay:** small steps with the 10 ms slider re-align cleanly once the total change passes 50 ms, instead of drifting in slowly.
- **Drop counter:** one render stall counts once (the catch-up frames after it are no longer counted again). The XML API keeps the old number as `droppedRaw`.
- API test hooks `AVSyncOpen` / `AVSyncClose` (this Mac only).

## 2.9.1 — lighter UI, A/V Sync window polish, per-source audio delay

_Released 2026-12-12_

- **Input tiles and the mixer are lighter.** Every input tile used to redraw whenever any file played or any input's status changed (up to 10 times a second); now only the tile that changed does. This was the stutter when scrolling or dragging with many inputs.
  - Status text and the audio-track flag are only announced when they change.
  - NDI health dot: one shared poll instead of a timer per tile, and a redraw only when the colour changes. The numbers are in the Statistics window.
- **Per-source audio delay in the FX menu.** Every input channel in the main window and the Audio Mixer window: **FX › Audio delay … ms** (±1-frame buttons, 10 ms slider, **Reset**, Measure). A delayed channel shows `+120ms` on its FX button. The Audio Mixer window's per-channel field is now a read-only badge.
- **FX settings no longer cut off text.** Wider popover, labels never truncated (English too).
- **A/V Sync Measure › Lip Sync Check.**
  - When there is nothing to judge, it shows the **last value** and how long ago, instead of "Can't tell".
  - The preview picture and the face/mouth boxes come from the same frame, so the boxes no longer lag.
  - Scope-style graphs: 1 s ticks, a "now" line, a mirrored sound envelope; 0.3 s averaging and a 10–95 % range so spikes don't flatten the trace.
  - Less CPU/GPU: face analysis 5 times a second (2.5 when only watching) on a ≤ 320-line copy, no new picture per frame, window updates 4 times a second, lip/sound correlation twice a second.
- Test signals now get a mixer channel (fader, mute, FX, delay).
- Changing the language in Settings updates the remote-control status text at once.
- Docs: personal paths in old handoff notes and a test log replaced with `~`.

## 2.9.0 — A/V sync measure, 6 s audio delay, NDI health, phone pages

_Released 2026-12-12 together with 2.9.1 (no separate 2.9.0 download)_

- **A/V sync measure (new window).** ⋯ Tools › A/V Sync Measure…, or **Measure…** next to Audio delay in an input's ⚙ › Audio.
  - **Precise (flash + beep):** briefly sends the Test Signal to an unused DeckLink or NDI output (or PGM when nothing is on air) and measures the offset in ms on an input that receives it back (a camera filming the monitor, or a cable loopback). Ten events at uneven intervals, median shown; beyond ±1 s it says "Out of range" instead of a value. If recording, streaming or an output starts mid-run, the test signal is dropped in that same frame.
  - **Lip Sync Check:** on any file, camera, NDI input or PGM, it uses only shots of **one person talking** and matches mouth movement against the sound (the Mac's built-in face detection; no internet). Voice-over shots, groups and profiles are skipped automatically. Checked on a real 24-minute poker show recording: original +10 ms, audio +100 ms → +110 ms, −80 ms → −70 ms. "Keep watching on air" (off by default) only marks the input tile.
  - Nothing changes until you press **Apply**; ⌘Z undoes it. After one Apply you measure again.
- **Per-input audio delay up to 6 s.** Live inputs (cameras, NDI, Dante and other audio devices) 0 to +6000 ms; file inputs −1000 to +6000 ms (files can also play the sound earlier). Set it in the input's ⚙ › Audio or on **each channel in the Audio Mixer window**, with ±1-frame buttons. Changing it on air fades briefly, so there's no click.
- **No click when a file re-syncs.** Re-aligning a file's sound on air now fades for 5 ms.
- **NDI input health.** A status dot on NDI input tiles (green OK · yellow recent drops, late frames or no new frame for over 1 s · red disconnected). Statistics › Network lists resolution, fps, drops, queue and last-frame age; Pre-flight Check warns; the XML API has `<ndiStats>`.
- **New-version notice.** Once a day HongMix reads only the latest version number from GitHub and shows "A new version is available · Updating is recommended" with a download link in **Pre-show Check › Network**. No server or account, no pop-ups, no automatic install. Turn it off in Settings › About › Updates; it also stays off when the internet speed test is off.
- **Phone and web pages.**
  - **Instant updates (push)** option (Settings › Web server, off by default): the web remote and tally get changes immediately; a lost link is noticed within 3 s and they fall back to polling.
  - **Tally vibrate and flash:** red flash + two vibrations on Program, green + a short one on Preview. Can be turned off on the page.
  - **Keep screen awake** on every phone page.
  - **Home-screen app** (Android and iPhone): opens like an app, without the address bar.
  - **Status badge:** latency in ms, other devices, "Another device just made a change".
  - **Hold to run risky buttons** (option, off by default): REC, STREAM, EXTERNAL and FTB run after a 1-second press and hold.
  - **Role pages:** `/?role=camera` (big tally for camera operators), `role=audio` (audio only); the default is the full remote for the director.
  - Smoother Korean and English wording on the web pages.
- Korean UI: "tally" is now spelled "탤리" everywhere.
- Fixes since 2.8.9:
  - **API format string back to the old spelling.** `format` in the XML API, `/companion.json` and the web remote is written as before 2.8.9 again, with a space: "1080p 29.97". New fields: `formatLabel` in `/companion.json` and the web remote, the way the app shows it ("1080p29.97", "1080i50"), and `scan` in `/companion.json` ("p" or "i").
  - **59.94 Test Signal sound on time.** Beeps were one frame late at 59.94 and 60 fps; now in step (measured in recordings: +16.7 ms → +0.1 ms).
  - **Saved output rate above the program rate.** An output saved with a higher frame rate than the program now starts at the program rate instead of failing, and the output editor no longer shows an empty rate picker.
  - **New project keeps interlaced scan.** Creating a new project no longer resets Scan to progressive.
  - **Hidden interlaced flag cleared.** Switching to a frame rate that has no interlaced mode also clears the interlaced setting.
  - **Interlaced weave.** Fields are never paired from frames two apart.
  - **NDI interlaced flag** is now set thread-safely.
  - **English MultiView editor:** label options wrap, the Reset button is never clipped and the cell popup wraps long items.

## 2.8.9 — Recording A/V sync, interlaced output and per-output format

_Released 2026-12-12 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.9)_

- **Recording A/V sync fixed.** Media-file sound is now mixed in step with the frame on screen (after a start, cue, fade or pause), and Test Signal beeps land on their own frame. Measured in recordings: within ±6 ms at 23.976, 25, 29.97, 50 and 59.94 fps (2.8.8: files up to ±1 frame, Test Signal about 0.2 s late). Replay exports and live outputs use the same mix.
- **Interlaced output.** **Settings › Video › Scan**: progressive (default) or interlaced at 1080i50, 1080i59.94, 1080i60, PAL 576i50 and NTSC 480i59.94 (NDI only). DeckLink uses the card's interlaced mode, NDI the interleaved flag; recording and streams stay progressive.
- **Per-output format.** Each NDI or DeckLink output can send its own resolution, p/i and frame rate (default: same as program). Scaling runs on the GPU; integer ratios such as 59.94→29.97 or 50→25 are clean, other conversions show a judder warning. DeckLink lists only the modes the card supports.
- **One way to write frame rates.** 23.976, 24, 25, 29.97, 30, 50, 59.94, 60 everywhere (no more 23.98), with the scan letter on the resolution: 1080p23.976, 1080i59.94, 720p50. The Settings menu adds short notes (24p NTSC · film, PAL, NTSC, exact). The API/web/Companion format string drops its space: "1080p59.94" (reverted in 2.9.0).

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.9/01-video-settings-en.png" alt="HongMix 2.8.9 video settings with frame-rate notes and scan" width="100%"><br><sub>Frame rates with notes, and the new Scan (p / i) choice</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.9/02-output-format-en.png" alt="HongMix 2.8.9 per-output format" width="100%"><br><sub>Per-output format: 1080p25 from a 1080p50 program</sub></td>
  </tr>
</table>

## 2.8.8 — Test Signal input

_Released 2026-12-12 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.8)_

- **Test Signal input.** **Add Input › Test Signal** makes a test card inside the app, with no file, at the project's resolution and frame rate. Pattern: SMPTE color bars 75% or 100%, grayscale or black, with a 0–100% sweep track in the black band at the bottom.
- **A/V sync and left/right check.** A white bar runs left ↔ right (round trip 1, 2 or 4 s). On the frame it touches the left end, **only the left channel** beeps, a big **L** box lights green and the frame flashes white; the right end does the same for **R**. Each beep starts on the first sample of its frame and lasts one frame, so the gap between flash and beep at the far end (recording, stream, monitor) is that path's A/V offset. **Sweep only** drops the flash; **Flash only** gives one white frame and a beep every second (alternate L / R, both, L only or R only).
- **Audio.** Sync beeps, a continuous tone or off. L and R each on or off, 400 Hz–2 kHz, level −20 dBFS by default.
- **Countdown.** mm:ss:ff counting down one frame at a time. At zero: loop, hold at 0, black, or cut to another input (only while the test signal is on Program; **Restart** arms it again).
- **On-screen info.** Timecode (TC, time of day or elapsed), frame number, input name · resolution · fps and one line of your own text, each on or off, top / center / bottom left / bottom right. The frame number follows the output frame clock, so a dropped output frame shows as a skipped number.
- **Safety.** A TEST badge on the tile turns into a red **⚠ TEST SIGNAL** on Program and on the MultiView Program cell. An unused test signal costs nothing. Older versions open it as plain SMPTE bars. API: `AddInput&Value=TestSignal`, `Restart&Input=n`.

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.8/01-test-signal-en.png" alt="HongMix 2.8.8 Test Signal with the L box lit" width="100%"><br><sub>Test Signal: bars, sweep, L/R boxes and stamps</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.8/02-test-signal-settings-en.png" alt="HongMix 2.8.8 Test Signal settings" width="100%"><br><sub>Pattern, sync mode, audio and countdown in one sheet</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.8/03-multiview-warning-en.png" alt="HongMix 2.8.8 TEST SIGNAL warning in MultiView" width="75%"><br><sub>Red ⚠ TEST SIGNAL warning on the Program cell</sub></td>
  </tr>
</table>

## 2.8.7 — Scopes and meters in MultiView

_Released 2026-12-12 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.7)_

- **Scopes and meters in MultiView.** Any MultiView cell can be a **waveform, RGB parade, vectorscope or histogram** of Program, Preview or one input, or an **audio meter** cell with Master, every enabled bus and every input with sound (yellow from −18 dBFS, red from −6 dBFS). **Audio meter on the right edge** adds a stereo meter to an input, Preview or Program cell. They show wherever that MultiView goes: monitors, Output 2–4, NDI and recording. Analysis is shared at 10 Hz for at most 4 sources, and nothing runs while no cell uses it. Older versions open such a cell as an empty cell.

<table>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.7/01-multiview-scopes-meters-en.png" alt="HongMix 2.8.7 MultiView with scopes and audio meters" width="75%"><br><sub>MultiView with waveform, parade, vectorscope, histogram and meters</sub></td>
  </tr>
</table>

## 2.8.6 — Several HyperDecks and Videohubs

_Released 2026-12-10 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.6)_

Add as many HyperDecks and Videohubs as you need, each at its own address and with its own name (Settings › Blackmagic). An input linked to a deck shows the deck name, current clip, time left and ● REC / ⏮ / ▶⏸ / ⏭ on its tile. Add `Device=` (number or name) or `Input=` to any HyperDeck or Videohub API function; without it, device 1 is used. Both tools stay off by default. HongMix 2.8.6 includes community contributions from [@otiumvisuals](https://github.com/otiumvisuals) — thank you! Render-thread improvement ideas came from Hawk_Super on Reddit.

| English | 한국어 |
|---|---|
| ![Blackmagic device settings](docs/screenshots/2.8.6/01-blackmagic-en.png) | ![블랙매직 장비 설정](docs/screenshots/2.8.6/01-blackmagic-ko.png) |
| ![HyperDeck controls](docs/screenshots/2.8.6/02-hyperdeck-en.png) | ![HyperDeck 제어](docs/screenshots/2.8.6/02-hyperdeck-ko.png) |
| ![Videohub device tabs](docs/screenshots/2.8.6/03-videohub-en.png) | ![Videohub 장비 탭](docs/screenshots/2.8.6/03-videohub-ko.png) |
| ![HyperDeck input tile](docs/screenshots/2.8.6/04-hyperdecktile-en.png) | ![HyperDeck 입력 타일](docs/screenshots/2.8.6/04-hyperdecktile-ko.png) |

## 2.8.5 — Web server and phone pages

_Released 2026-12-10 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.5)_

| English / desktop | Korean / phone |
|---|---|
| ![Web server settings](docs/screenshots/2.8.5/01-webserver-en.png) | ![웹 서버 설정](docs/screenshots/2.8.5/01-webserver-ko.png) |
| ![Bottom bar](docs/screenshots/2.8.5/02-bottombar-en.png) | ![하단 바](docs/screenshots/2.8.5/02-bottombar-ko.png) |
| ![Talent phone page](docs/screenshots/2.8.5/03-web-talent-phone-ko.png) | ![Talent full-screen phone page](docs/screenshots/2.8.5/04-web-talent-fullscreen-phone.png) |
| ![Mixer phone page](docs/screenshots/2.8.5/05-web-mixer-phone.png) | ![Video Cue phone page](docs/screenshots/2.8.5/06-web-videocue-phone-ko.png) |
| ![Remote phone page](docs/screenshots/2.8.5/07-web-remote-phone-en.png) | ![리모트 휴대폰 화면](docs/screenshots/2.8.5/07-web-remote-phone-ko.png) |
| ![Tally phone page](docs/screenshots/2.8.5/08-web-tally-phone-en.png) | |

## 2.8.4 — Storage and automatic recovery

_Released 2026-12-10 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.4)_

| English | 한국어 |
|---|---|
| ![Storage settings](docs/screenshots/2.8.4/01-storage-en.png) | ![저장 공간 설정](docs/screenshots/2.8.4/01-storage-ko.png) |
| ![Recordings](docs/screenshots/2.8.4/02-recordings-en.png) | ![녹화 파일](docs/screenshots/2.8.4/02-recordings-ko.png) |
| ![Recovery settings](docs/screenshots/2.8.4/03-recovery-settings-en.png) | ![자동 복구 설정](docs/screenshots/2.8.4/03-recovery-settings-ko.png) |
| ![Recovery banner](docs/screenshots/2.8.4/04-recovery-banner-en.png) | ![복구 안내](docs/screenshots/2.8.4/04-recovery-banner-ko.png) |
| ![Recovery complete](docs/screenshots/2.8.4/05-recovery-done-en.png) | ![복구 완료](docs/screenshots/2.8.4/05-recovery-done-ko.png) |

## 2.8.3 — X-Touch and mixer channels

_Released 2026-12-09 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.3)_

| English | 한국어 |
|---|---|
| ![X-Touch and MIDI settings](docs/screenshots/2.8.3/01-xtouch-midi-settings-en.png) | ![X-Touch와 MIDI 설정](docs/screenshots/2.8.3/01-xtouch-midi-settings-ko.png) |
| ![Mixer channel name](docs/screenshots/2.8.3/02-mixer-channel-name-en.png) | ![믹서 채널 이름](docs/screenshots/2.8.3/02-mixer-channel-name-ko.png) |

## 2.8.2 — Streaming, reframing and detailed EQ

_Released 2026-12-09 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v2.8.2)_

| English | 한국어 |
|---|---|
| ![Streaming settings](docs/screenshots/2.8.2/01-stream-settings-en.png) | ![스트리밍 설정](docs/screenshots/2.8.2/01-stream-settings-ko.png) |
| ![Platform recommendations](docs/screenshots/2.8.2/02-platform-list-en.png) | ![플랫폼 권장값](docs/screenshots/2.8.2/02-platform-list-ko.png) |
| ![Detailed EQ and spectrum](docs/screenshots/2.8.2/03-detailed-eq-spectrum-en.png) | ![상세 EQ와 스펙트럼](docs/screenshots/2.8.2/03-detailed-eq-spectrum-ko.png) |
| ![Vertical 9:16 blur](docs/screenshots/2.8.2/04-vertical-9x16-blur-en.png) | ![세로 9:16 블러](docs/screenshots/2.8.2/04-vertical-9x16-blur-ko.png) |

## 1.4.2 — Display output for macOS Spaces and Monochrome skin

_Released 2026-11-07 · [release notes](https://github.com/HongMix/HongMix/releases/tag/v1.4.2)_

- **Display output fixed for macOS Spaces:** Output Window and borderless Display Fullscreen stay on the active desktop. The green button fills the current display without creating a stranded black full-screen Space; Esc, double-click or right-click returns to a window.
- **Focused output settings:** Record, External (NDI / DeckLink) and Stream each have their own settings window. External also routes Output 2–4; Stream includes dual-path backup controls.
- **Monochrome operator skin:** a restrained black-and-white skin uses color only for Preview, Program, ON AIR and warnings. The original skin remains available in Settings.
- **Monitoring workflow:** Display settings, Replay and Scopes are now direct bottom-bar controls. Statistics & Monitoring runs in an independent movable window.
- **Validated:** the display regression suite passed 16/16 steps in both normal and macOS full-screen switcher states. Multi-display hardware testing is still pending.
- Public screenshots use generated test patterns only—no people, third-party program footage or stream keys. See the [English release notes](docs/RELEASE-NOTES-1.4.2.md) or [한국어 릴리스 노트](docs/RELEASE-NOTES-1.4.2.ko.md).

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-main-switcher-test-patterns.png" alt="HongMix 1.4.2 Monochrome main switcher with generated test patterns" width="100%"><br><sub>Monochrome switcher · generated 59.94p test patterns</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-display-settings-test-patterns.png" alt="HongMix 1.4.2 Display Output settings" width="100%"><br><sub>Output Window / Display Fullscreen and source selection</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-statistics-monitoring-test-patterns.png" alt="HongMix 1.4.2 Statistics and Monitoring window" width="100%"><br><sub>Independent Statistics &amp; Monitoring window</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/1.4.2/1.4.2-external-output-settings.png" alt="HongMix 1.4.2 External output settings" width="100%"><br><sub>NDI / DeckLink and Output 2–4 routing</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/1.4.2/1.4.2-stream-settings.png" alt="HongMix 1.4.2 Stream settings" width="75%"><br><sub>Dedicated RTMP/SRT settings and dual-path backup stream</sub></td>
  </tr>
</table>

## Earlier interface screenshots (2.0.5–2.8.1)

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/01-extra-features-videohub-hyperdeck-en.png" alt="HongMix 2.8.1 extra features" width="100%"><br><sub>Videohub and HyperDeck options, off by default</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/04-scripts-en.png" alt="HongMix 2.8.1 Scripts" width="100%"><br><sub>Short API sequences with Sleep</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/2.8.1/06-remote-studio-en.png" alt="HongMix 2.8.1 Remote Studio" width="75%"><br><sub>Remote Studio SRT link with mix-minus</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/01-파일메뉴-프로젝트저장-PR95-en.png" alt="HongMix 2.7.0 Save Project menu" width="100%"><br><sub>Save Project… is back on macOS 26</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/02-Tools메뉴-PR99-en.png" alt="HongMix 2.7.0 Tools menu" width="100%"><br><sub>Optional standalone Tools menu</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/05-오디오입력-목록숨김-PR96-en.png" alt="HongMix 2.7.0 audio input list option" width="100%"><br><sub>Keep an audio input only in the mixer</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.7.0/07-원격제어-웹페이지허용-PR109-en.png" alt="HongMix 2.7.0 X-HongMix-Key guidance" width="100%"><br><sub>X-HongMix-Key guidance and protection</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-main-switcher-test-patterns.png" alt="HongMix 2.0.5 main switcher with generated test patterns" width="100%"><br><sub>Main switcher · generated test patterns</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-ptz-control-test-patterns.png" alt="HongMix 2.0.5 PTZ control window" width="100%"><br><sub>Independent multi-camera PTZ control</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-new-input-types.png" alt="HongMix 2.0.5 new input types" width="100%"><br><sub>Photos, PDF Slides and Virtual Set inputs</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-recording-safety.png" alt="HongMix 2.0.5 recording safety settings" width="100%"><br><sub>Backup recording and disk rollover</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-stream-monitor.png" alt="HongMix 2.0.5 stream monitor" width="100%"><br><sub>Per-destination stream health</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.0.5/2.0.5-midi-settings.png" alt="HongMix 2.0.5 MIDI settings" width="100%"><br><sub>MIDI learn, templates and LED tally</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.5.1/en-main.png" alt="HongMix main switcher with mixer" width="100%"><br><sub>Main switcher with Preview, Program and the Audio Mixer</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.5.1/en-audio-mixer.png" alt="HongMix Audio Mixer" width="100%"><br><sub>Audio Mixer: Master, buses, FX and share link</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.0/en-02-layers-editor.png" alt="HongMix Layers editor" width="100%"><br><sub>Layers editor: up to 10 layers, crop, align and presets</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.10/en-multiview.png" alt="HongMix MultiView editor" width="100%"><br><sub>MultiView editor: seven layouts, names and tally borders</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.4.2/en-videocue.png" alt="HongMix Video Cue" width="100%"><br><sub>Video Cue: GO / STOP / PANIC cue list</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.4.2/en-multilayouts.png" alt="HongMix MultiLayouts" width="100%"><br><sub>MultiLayouts: eight-box scenes with animated changes</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.10/en-talentcue.png" alt="HongMix Talent Cue" width="100%"><br><sub>Talent Cue: stage timer and presenter messages</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.8.1/05-teleprompter-en.png" alt="HongMix Teleprompter" width="100%"><br><sub>Teleprompter with display profiles and PIN control</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.3.6/en-captions.png" alt="HongMix live captions" width="100%"><br><sub>On-device live captions with translation</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.1.1/en-03-preshow-check.png" alt="HongMix Pre-show Check" width="100%"><br><sub>Pre-show Check: Mac, network and devices at launch</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.4/en-05-web-remote-switcher.png" alt="HongMix web remote on a phone" width="60%"><br><sub>Web remote on a phone</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/2.2.4/en-08-tally.png" alt="HongMix camera tally page" width="60%"><br><sub>Camera tally page</sub></td>
  </tr>
</table>
