# 22. Mac Link (3.0.8)

Use it to split [Replay](10-replay-captions.md#instant-replay) or the [audio mixer](07-audio-mixer.md) and other tools between two Macs. Each Mac runs the full HongMix, and a PIN joins them.

- **Main Mac**: the Mac that runs the show.
- **Sub Mac**: the Mac that helps. It is still a complete HongMix with its own inputs, and for each of **Replay, Audio Mixer, Teleprompter, Talent Cue, Video Cue and Clip Studio** you choose whether that window operates **This Mac** or the **Main Mac**. The default is **This Mac**.
- **Cutting, streaming and recording are done on each Mac separately.** The sub Mac sends no cut, stream or stop-recording command. But when it operates the main Mac's Replay or Video Cue, buttons such as **TAKE clip** and **GO** can change what is on air on the main Mac. It can also start and stop Replay recording.
- The link is encrypted. Mac Link is off by default, and while it is off nothing changes.

## First connection

1. Install **the same HongMix version** on both Macs.
2. Connect both Macs **by cable** to the same router or switch.
3. Open the window on both: bottom bar **⋯ Tools › Mac Link…** (also in the **Window** menu).
4. On the main Mac, click **This Mac Is Main**. A six-digit **PIN** appears.
5. On the sub Mac, click **This Mac Is Sub**. Choose the main Mac under **Main Macs Found**.
6. Enter the PIN on the sub Mac and click **Connect**.
7. If the main Mac is not listed, type the address shown on the main Mac under **Connect by Address**, then do step 6. Allow local network access if macOS asks.

A PIN works **once**, for **10 minutes**. A wrong try replaces it with a new one, and five wrong tries in a row close it; click **Create PIN** again. Up to 4 sub Macs can connect.

After the first connection the Macs reconnect by themselves the next time HongMix starts. After **Disconnect** you need a new PIN.

## Choosing which Mac a window operates

On the sub Mac, choose for each tool under **Operates** in the **Mac Link** window. While connected you can also switch in the strip at the top of the tool's window.

| Tool | With the main Mac chosen |
|---|---|
| **Replay** | The main Mac's recording, IN·OUT, angles, speed, clips and settings |
| **Audio Mixer** | The main Mac's channels, buses, FX and Master (the Audio Mixer **window** only; the mixer in the main window is always this Mac's) |
| **Teleprompter** | The main Mac's script, speed, text and output profiles |
| **Talent Cue** | The main Mac's messages on the talent screen |
| **Video Cue** | The main Mac's playlists and GO |
| **Clip Studio** | The main Mac's running recording, and its Video Cue for your items |

- The strip shows **This Mac** or the main Mac's name. Look at it before you operate.
- On the main Mac, clear a box under **Windows this sub Mac may operate** to block that window for that sub Mac. The window is then dimmed there and says why.
- Where the main Mac would ask first (Show Lock, deleting and so on), the sub Mac asks the same question.
- Companion, Stream Deck and API commands run on **the Mac that receives them**, whatever this window says.

## Sharing Replay

On the sub Mac, the Replay settings have Mac Link rows at the top.

**1. Which Mac records?**

| Choice | Meaning |
|---|---|
| **Main Mac** | The main Mac records and plays. The sub Mac only operates it |
| **This Mac (sub)** | The sub Mac records. It takes load off the main Mac |

**When the main Mac records — 2. Where do you watch the pictures?**
- **The main Mac's monitor**: watch the main Mac's screen. Almost no network use.
- **This Mac, as one picture**: decks A·B and CAM 1–4 arrive as one picture. Both Macs need OMT or NDI.

The main Mac plays directly, so there are no files to send.

**When the sub Mac records**
1. Get the cameras in: by your own capture cards, or from the main Mac with [Getting the main Mac's cameras](#getting-the-main-macs-cameras) below. Choose for each CAM under **2. How do the cameras arrive?**: pick **OMT** or **NDI** and then the **Camera of the main Mac**. It is ticked in the Mac Link window too and becomes the source of that CAM by itself.
2. For a CAM on a capture card, pick its input under Replay sources.
3. Choose under **3. How does it go to the main Mac?**
4. In the **Mac Link** window, under **This Mac's Replay to the Main Mac**, turn on **Send to the main Mac** (off by default).

| Way | On the main Mac |
|---|---|
| **Live playback picture** | Decks A·B arrive as the inputs **Sub Replay A** and **Sub Replay B** (OMT or NDI). With **SDI**, nothing goes over the network: add a DeckLink output on the sub Mac with Replay A or B as its source, and take it in on the main Mac with a capture card |
| **Copy the clip files** | Each new clip is copied in its recorded quality to `Movies/HongMix/Sub Replay` on the main Mac. After a lost connection it goes on where it was |
| **Shared folder** | Clips are saved into a folder both Macs open (a NAS, for example). Click **Check** first to confirm both see the same folder |

Clips that arrive as files appear in the main Mac's Replay clip list. Once a clip has arrived its **A and B buttons** light up and it plays on Replay deck A or B. You can also play it from Video Cue's **'Replays'** list. On the main Mac you can turn on **Add received clips to Video Cue's 'Replays' list automatically**.

If you change a clip's IN, OUT or angle on the sub Mac after it was sent, it is sent again by itself **once you have left it alone for three seconds**. Until the new file has arrived the main Mac keeps using the earlier one, and a clip that is playing on a deck is not interrupted. The earlier file stays in the folder. Meanwhile the sub Mac's **Mac Link** window says **The main Mac's clip has the earlier IN, OUT or angle**.

## Getting the main Mac's cameras

In the sub Mac's **Mac Link** window, check cameras under **Get Cameras from …**. Each appears as an input on the sub Mac.

- **Method**: **Automatic (OMT first)**, **OMT**, **NDI**. The method must be installed on both Macs.
- **Quality**: High, Normal or Low quality (OMT). NDI has one quality. When several sub Macs receive the same camera, it **keeps the quality it already has**, so a picture on air is not interrupted.
- Cameras that share a name get a short sign at the end of their network name. They do not change places when the main Mac starts again.
- A choice that interrupts a picture on air (way, quality, which Mac records …) asks first.
- If the estimated Mbps and share of the network turn orange, use fewer cameras or a lower quality.
- Unchecking stops the sending; the input stays. A camera that is on air cannot be unchecked.

## The other windows on the main Mac

- **Video Cue**: you see the **moving picture** of the player shown in the window. It comes without sound and small (at most 1280×720, 30 pictures a second; when no new picture comes for more than 0.3 s, an orange label says **Main Mac · Picture Frozen**), and the main Mac stops sending it within a few seconds when you close or cover the window. If the two Macs have neither OMT nor NDI, or the signal is lost, you see a **still picture** instead. There is **no listening on headphones**. Files are chosen from the main Mac's Movies, Pictures, Music, Desktop or Downloads folders or an external disk. A file of the sub Mac dropped on the list is sent to `Movies/HongMix/Sub Video Cue` on the main Mac, then added to the end of the list that was shown when the sending began. If a package of the same name is already there, HongMix asks first; the old folder goes to the main Mac's Trash.
- **Teleprompter**: while Mac Link is on, HongMix asks which text to keep if the same block was also changed somewhere else before you click **Apply**.
- **Talent Cue**: a logo or background picture sent between the Macs can be up to **6 MB**.
- **Audio Mixer**: **Open Plugin Settings…** in the FX menu changes the values of the main Mac's plugin. They appear as a **list of values** (sliders, switches, menus), not as the maker's own design. **Plugin Manager…** opens the main Mac's plugin list, and the audio matrix can float in a window of its own for the main Mac. **Scan again** is refused while the main Mac is streaming or recording.

## Clip Studio on the sub Mac

Clip the show on the sub Mac while the main Mac records it.

1. On the main Mac, share the recording folder: **System Settings › General › Sharing › File Sharing**. The sub Mac needs to be allowed to write in it.
2. On the sub Mac, choose the main Mac for **Clip Studio**.
3. Open **Clip Studio**. The main Mac's running recording opens by itself. If the folder is not connected yet, a bar says so: click **Connect…**, or **Choose Folder…** when it is connected already.
4. Mark and clip as usual. **To Item…** puts the clips into Video Cue on the main Mac, in the input **Clip Studio**, and says when they are there. Nothing goes on air by itself.

- The video stays in the shared folder; only names go over the link. **Receive from Other Mac** is not needed for this.
- Clips are written into the `Clips` folder next to the recording. When an item can't be sent they are still there.
- A file on the sub Mac itself can be opened too. Items from it are made on the sub Mac.

## When the link drops

- The strip turns orange and says **Connection to the main Mac lost**. The window keeps the last state, dimmed.
- It **never switches to This Mac by itself**. Clicks made while the link is down are not stored and sent later.
- The show on the main Mac goes on. The sub Mac reconnects automatically.
- Cameras and the combined Replay picture sent to the sub Mac stop, and come back after reconnecting.
- If you cannot wait, choose **This Mac** in the strip yourself. After you connect to a different main Mac, every window starts at **This Mac**.

## Limits

- Messages from the main Mac appear in the sub Mac's language. Error texts of macOS or a plugin appear as they come.
- The sub Mac has no window with a plugin's own design, only the list of values. With 3.0.8 on the main Mac, plugin settings and the plugin manager stay on the main Mac.
- Video Cue on the sub Mac has no pre-listening, and its moving picture needs OMT or NDI.
- Install **the same version** on both Macs. Versions whose link format differs cannot connect.
- Sending pictures over the network (cameras, the combined picture, decks) needs OMT or NDI on both Macs (not for the SDI or capture card ways).

---

[← 21. ME 2](21-me2.md) · [Contents](README.md)
