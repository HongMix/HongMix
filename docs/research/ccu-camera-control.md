# CCU camera control from the Mac: research for HongMix

Date: 2026-12-13. Goal: a CCU window in HongMix that controls the cameras on our inputs directly from the Mac,
like Middle Things' Middle Control Pro does next to an ATEM.
Every claim has a source. **Unconfirmed** = not found in a primary source. "Read here" = I read the vendor PDF myself
(`pdftotext`); the PDFs themselves were not kept.

## 1. Middle Things (the reference product)

### 1.1 Products

| Product | What it is | Source |
|---|---|---|
| Middle Control | Free camera-control app for macOS and Windows. The free tier covers up to 15 cameras, presets, gimbal control and Companion. "Camera control is now free for everyone" since 4.0. | https://www.middlethings.co/ , https://www.newsshooter.com/2026/09/15/middle-control-4-0-control-200-camera-models-from-one-free-app/ |
| Middle Control Pro | **macOS only**, one-time unlock, 30-day trial, 2 devices per license. Adds multiview (up to 9 cameras), **ATEM Link**, VISCA-over-IP controller input, automations, video output, Record Center. | https://www.middlethings.co/ , https://www.middlethings.co/download |
| APC-R Mini | Sits on the RSA port of a DJI RS gimbal. Ethernet with Wi-Fi fallback, plus **Bluetooth to Blackmagic cameras** (shutter, iris, WB, gain, focus, plus ATEM CCU lift/gamma/saturation/sharpening) and a built-in red/green tally. The **Lite** version is Ethernet only: no Wi-Fi, no Bluetooth, no tally. | https://www.middlethings.co/apcr-mini/ |
| APC-R | **Discontinued**. Its successor is the APC-R Mini. It has SBUS (Ronin-S/SC/2) and CANBUS gimbal links, the same Bluetooth control of Blackmagic cameras, and an external tally (Middle Tally). | https://www.middlethings.co/apc-r-controller/ |

Current versions: macOS 4.2.2 (macOS 13+, Intel and Apple Silicon), Windows 4.2.0 beta (https://www.middlethings.co/download).
Changelog: https://www.middlethings.co/support/changelog-mac/. Things to note from it: 4.1.0 (28-10-2026) added Nikon, Telycam, AIDA and
iPad/Android through the Blackmagic Camera app, plus "more accurate iris, ISO, shutter, WB, focus" over ATEM Link. 4.2.1 added a
**confirmation before "Stop All" once recording has run 30 s**. 4.0.4 shows *why* a control is grayed out.

### 1.2 Supported cameras and links

From https://www.middlethings.co/support/docs/compatibility/ (the interactive per-model feature matrix did not load, so the parameters come from the brand pages linked in the table).

| Brand | Models (summary) | Link | Parameters documented | Brand page |
|---|---|---|---|---|
| Blackmagic | URSA Cine 12K/17K/Immersive, URSA Broadcast G1/G2, URSA Mini Pro G1/G2, PYXIS 6K/12K, Cinema Camera 6K, Pocket 4K/6K G1/G2/Pro, Micro Studio 4K G1/G2, Studio Camera 4K Plus/Pro/6K Pro (G2) | APC-R Bluetooth, ATEM SDI/HDMI, Ethernet (REST, some need beta firmware 8.6/9.4/10.0) | Iris, focus, record, peaking/false color/zebra, F1–F6 buttons (LAN only). Through the APC-R: shutter, iris, WB, gain, focus, lift/gamma/sat/sharpening. HDMI ATEM Minis: some functions only for camera 1. Running ATEM and LAN control together is not supported. | https://www.middlethings.co/support/docs/camera-control/blackmagic-cameras/ |
| Sony | Alpha (A7 IV/V, A7S III, A7R IV/V/VI, A7C II, A7CR, A6700, A9 II/III, A1/A1 II, ZV-E1, ZV-E10 II, ILX-LR1), Cinema Line/camcorders (FX2, FX3/3A, FX30, FX6, FX9, Burano, NX800, Z190/200/280/300/380), PTZ (BRC-AM7, FR7), VISCA PTZ (SRG-X/A/XP/XB/XS/AS), legacy BRC (control only) | Wi-Fi / Ethernet (USB-LAN: RTL8153/AX88179 only), **macOS only** | Focus, iris, WB, shutter (SPEED/ANGLE/VAR), ISO/Cine EI, tint, record (also "All"), AF point, menu, C1–C6, presets, tally (FR7/AM7), PTZ, auto tracking. **ND and paint not mentioned.** Pairing **or** Access Authentication (user/password). | https://www.middlethings.co/support/docs/camera-control/sony-cameras/ |
| Canon (XC) | C500 II, C400, C300 III, C80, C70, C50, XF605, CR-N100/300/350/400/500/700, CR-X300 | Ethernet / Wi-Fi (adapters on some bodies) | Exposure, focus, record, monitoring. PTZ on CR-N/X. Auth "No Auth" or Basic. | https://www.middlethings.co/support/docs/camera-control/canon-cameras/ |
| Canon (CCAPI) | EOS R1, R5 II, R6 III, R50 V ready to use. R3/R5/R6/R7/R8/…, M-series, PowerShot need activation | Mostly Wi-Fi | Iris, ISO, shutter, WB, tint. Focus relative only. **No tally, no ND, no menu.** Each body needs a one-time CCAPI activation over USB with Canon's tool. | same |
| Panasonic AW/AK/AG/AJ | AW-HE/UE/HN/UN/HR/UR PTZ, AW-UB10/50, AK-UB300, AK-UBX100, AG-CX350/CX200, AJ-CX4000, AJ-UPX360/900 | Ethernet only | Camcorders: iris, gain (dB), shutter (steps), WB ATW/VAR/R-B gain, ND (CX350), focus, zoom (speed), record, red/green tally, master pedestal, saturation, tint, USER buttons. AW: exposure, focus, WB, ND, PTZ. | https://www.middlethings.co/support/docs/camera-control/panasonic-cameras/ |
| Lumix | GH5 II, GH7, S5IIX, S1 II/IIE/R II (USB-C LAN), BGH1, BS1H | Ethernet / Wi-Fi | not itemized | compatibility page |
| Z CAM | E2 family (incl. Mark II), P2-R1N PTZ | Wi-Fi / Ethernet | "exposure, focus, recording, monitoring". Login prompt if enabled. | https://www.middlethings.co/support/docs/camera-control/z-cam-cameras/ |
| VISCA PTZ (BirdDog, PTZOptics, Telycam, AIDA, Sony SRG…) | see compatibility page | Ethernet, UDP 52381 | PTZ, exposure, presets. Red tally from ATEM program (4.2.1+). PTZOptics needs a login for full exposure. | https://www.middlethings.co/support/docs/camera-control/visca-cameras/ |
| Others | OBSBOT Tail Air/Tail 2, Nikon ZR (+Z8/Z9/Z6 III/Zf/Z5 II/Z50 II untested), iPhone/iPad/Android through the Blackmagic Camera app's HTTP server | network | – | compatibility page |
| Not supported | RED (interest form), ARRI, DJI cameras, Fujifilm, GoPro, Sony VENICE/A7 III/FX5, Canon R5 C/XF705 | – | – | compatibility page |

DJI gimbals (RS2–RS5, Ronin) are controlled **through the APC-R hardware**, not a Mac protocol (compatibility page).

## 2. Protocols a third-party Mac app can use

### 2.1 Sony

| Item | Finding | Source |
|---|---|---|
| Camera Remote SDK | Version 2.02.00 (10-06-2026). Hosts: macOS 14.1+/15.1+/26.0+, Windows 11 (x86 only), Linux ARM/x64. Links: **USB, wired LAN, Wi-Fi**. Models: the Alpha list above, Burano, FX6 (v3+), FX3/3A, FX2, FX30, Z300/Z380/Z200, NX800, BRC-AM7, FR7 (v3+), ZV-E1, ZV-E10M2, RX1RM3, RX0M2. Apple Silicon native slice: **unconfirmed**. | https://support.d-imaging.sony.co.jp/app/sdk/en/index.html |
| SDK license | Free, commercial apps allowed. You may "incorporate a binary form of the library file … into the APPLICATION SOFTWARE in an inseparable way". You may **not** "share, distribute … the SOFTWARE", and no reverse engineering. The agreement has **no confidentiality clause** and does not mention headers or samples. Sony may terminate, after which copies must be destroyed within 2 weeks. | https://support.d-imaging.sony.co.jp/app/sdk/licenseagreement_d/en.html |
| What that means for a public GitHub repo | Shipping the dylib **inside the signed app bundle** fits "inseparable". **Committing the SDK (headers/dylibs) to the public repo would be "distributing the SOFTWARE"**, so keep it out of git and fetch it at build time from a private location. Whether headers count as "SOFTWARE" is not addressed: treat them as part of it. This is my reading, not legal advice. | same |
| Access | The SDK is requested through regional pages (EU: https://pro.sony/en_GB/digital-imaging/sdk-download, US: https://pro.sony/ue_US/digital-imaging/camera-remote-sdk-contact-us). | SDK page |
| Camera Remote Command (PTP) | Sony's extension of ISO PTP over USB, LAN and Wi-Fi (PTP-IP since 2024.1.0). "Available only to **corporate customers**". Some commands need a license installed on the camera. Host OS not stated. | https://support.d-imaging.sony.co.jp/app/cameraremotecommand/en/index.html |
| Pairing/auth | The camera offers either **Pairing** (first connect) or **Access Authentication** (user/password, SSH-encrypted, fingerprint confirmed on the camera). FX6/Burano/Z200/Z300/Z380/NX800 always use Access Authentication. The BRC-AM7 must have SSH enabled for SDK apps. | https://support.d-imaging.sony.co.jp/app/remotecameratool/en/instruction/1_2_connection.php , https://helpguide.sony.net/rc/brc-am7/v1/en/contents/wm_ssh.html , Middle Things Sony page |
| Sony PTZ (SRG/BRC/FR7/AM7) | VISCA over IP, UDP 52381 (see 2.6). | ILME-FR7 VISCA command list (read here): https://www.sony.jp/ls-camera/download/pdf/FR7/ILME-FR7_VISCA_command_list.pdf |

### 2.2 Blackmagic

All three paths below use the same **SDI Camera Control Protocol** message set (read here from *Blackmagic Camera Control*, Aug 2025:
https://documents.blackmagicdesign.com/DeveloperManuals/BlackmagicCameraControl.pdf, listed on
https://www.blackmagicdesign.com/developer/products/camera/sdk-and-software).

| Path | Details | Source |
|---|---|---|
| SDI Camera Control Protocol v1.6.2 | Packets: destination (0–254, 255 = broadcast), length, command, reserved, then for command 0: category, parameter, data type, operation (assign/offset). Groups of up to 32 messages, ≤255 bytes, carried in SMPTE 291M **DID/SDID 0x51/0x53 on VANC line 16** of the signal going *to* the camera (ATEM: the program return feed). Categories include 0 lens (focus, aperture f-stop/normalised/ordinal, autofocus, OIS, zoom), 1 video (WB K + tint, auto WB, shutter angle/speed, gain dB, ISO, ND stop, auto exposure, sharpening), 4 display (zebra, peaking, color bars, focus assist), 5 tally brightness, 8 color correction (**lift, gamma, gain, offset** RGBY, contrast, luma mix, hue/sat, reset), 10 media (record/transport), 11 PTZ. A separate **tally** packet uses DID/SDID 0x51/0x52 on line 15 (program/preview bits per camera). | Camera Control PDF pp. 96–107 |
| From a Mac without an ATEM | Option 1: embed those VANC packets in the return feed sent to the camera from a **DeckLink output**. Whether DeckLink output can carry custom VANC on our cards is **unconfirmed** (I could not fetch the DeckLink SDK manual). Option 2: through an ATEM, where the ATEM Switchers SDK (Nov 2026) has `IBMDSwitcherCameraControl` (Section 8). This is how Middle Control's ATEM path works. | https://documents.blackmagicdesign.com/DeveloperManuals/ATEMSDKManual.pdf (read here) |
| REST API | Base `http(s)://<camera>/control/api/v1/`, needs "Web media manager" enabled. The OpenAPI YAML is served at `/control/documentation.html`. Cameras: URSA Cine 12K LF/17K 65/Immersive, PYXIS 6K, Cinema Camera 6K, URSA Broadcast G2, Micro Studio 4K G2, Studio 4K Plus (G2)/4K Pro (G2)/6K Pro. Endpoints include `/lens/iris`, `/lens/focus`, `/lens/zoom`, `/video/iso`, `/video/gain`, `/video/shutter`, `/video/whiteBalance`, `/video/whiteBalanceTint`, `/video/ndFilter`, `/video/autoExposure`, `/colorCorrection/{lift,gamma,gain,offset,contrast,color,lumaContribution}`, `/transports/0/record`, `/camera/tallyStatus`, `/camera/colorBars`, plus a **notification websocket** for state changes (its URL path is **unconfirmed** in the PDF). The PDF describes no authentication for the camera API. Pocket 4K/6K appear on Middle Things' Ethernet list with beta 8.6 firmware but are **not** in Blackmagic's REST list. | Camera Control PDF pp. 3–95. Middle Things compatibility page |
| Bluetooth LE | Service **291D567A-6D75-11E6-8B77-86F30CA893D3**. Outgoing Camera Control 5DD3465F-1AEE-4299-8493-D2ECA2F8E1BB, Incoming B864E140-76A0-416A-BF30-5876504537D9, Timecode, Camera Status, Device Name, Protocol Version. Payloads are the same SDI protocol messages. Characteristics are encrypted, so the first write starts bonding and the camera shows a **6-digit PIN**. On macOS this works through CoreBluetooth with no hardware (our inference; Middle Control itself goes through the APC-R). | Camera Control PDF pp. 109–110 |
| License | The Camera Control and REST PDFs are public protocol documents ("our approach is to open up our protocols"). No SDK binary is needed for REST, BLE or VISCA. The DeckLink/ATEM SDKs are downloaded under a EULA. Their redistribution terms were **not confirmed** from a primary source (only a 2017–2019 mailing-list debate: https://ffmpeg.org/pipermail/ffmpeg-devel/2019-January/239452.html). | Camera Control PDF p. 96 |

### 2.3 Canon

| Item | Finding | Source |
|---|---|---|
| XC Protocol | IP API over HTTP/HTTPS. Models: CR-N100/300/350/400/500/700, CR-X300, C50, C70, C80, C300 III, C400, C500 II, XF605. Spec and API docs only through the **Canon Developer Programme** (registration). License and confidentiality terms **unconfirmed** (Canon EU pages returned 403 to me). | https://www.canon.co.uk/business/imaging-solutions/xc-protocol/ (search excerpt), https://snapshot.asia.canon/en/article/unlocking-seamless-multi-camera-control-with-canons-xc-protocol |
| CCAPI | Wi-Fi HTTP API (wired only on 1D X III, R3, and per Middle Things R1/R5 II). Platform-independent. Free. Obtained by application, from legal entities only. Bodies need USB activation. | https://asia.canon/en/campaign/developerresources/camera/cap , Middle Things Canon page |
| EDSDK | USB only, macOS 13–15, one camera per session per Canon, multi-camera issues on macOS 15. | same |
| License | Canon's developer-site terms say programme materials are "confidential" unless stated otherwise. The exact CCAPI/XC license was **not read**. Assume the spec cannot be published and ask Canon about an open-source client. | https://developers.canon-europe.com/developers/s/Terms%20and%20Conditions%20-%20Developers (search excerpt), https://asia.canon/en/campaign/developerresources/terms-conditions-for-digital-camera-software-development-kit-sdk |
| RC-IP100 / Browser Remote | No public protocol document found (**unconfirmed**). Older Cinema EOS models use "Canon Remote A" according to Cyanview (not primary). | https://support-next.cyanview.com/docs/camera-integrations/canon/canon-xc |

### 2.4 Panasonic

| Item | Finding | Source |
|---|---|---|
| AW PTZ HTTP/CGI | Public PDF, "© All Rights Reserved", no registration needed. `http://<ip>/cgi-bin/aw_ptz?cmd=%23P50&res=1` (pan/tilt, `#` commands) and `/cgi-bin/aw_cam?cmd=XXX:val&res=1` (camera). Pan/tilt commands need a 40 ms gap. No keep-alive. Only send on change. A **TCP update-notification** pushes changes made by other controllers. CCU parameters: iris mode/position, gain `OGU`, shutter, ND `OFT`, WB mode `OWS`, color temp, **R/B gain**, **master/R/G/B pedestal**, detail family, tally `#DA` + brightness. | AW-UE150/HE145 Interface Specifications 2022 (read here): https://eww.pass.panasonic.co.jp/pro-av/support/content/guide/DEF/UE150/AW-UE150HE145_InterfaceSpecification_E.pdf |
| AG-CX350/AJ-CX4000 | The same PTZ-protocol style over HTTP port 80 when IP REMOTE = ENABLE or NDI\|HX is on (CX350 v6.00+). | https://eww.pass.panasonic.co.jp/pro-av/support/content/guide/DEF/CX350_CX4000_Command_for_PTZ_Control_Protocol.pdf (search excerpt) |
| LUMIX SDK / Tether | The LUMIX SDK was Windows-only, USB, with a LAN API for the BGH1 only (Panasonic JP page, possibly dated). License terms not found (**unconfirmed**). | https://panasonic.jp/dc/software.html (search excerpt) |

### 2.5 Z CAM

HTTP JSON API: `/ctrl/session?action=occupy` claims control (409 = taken), `/ctrl/get?k=iso`, `/ctrl/set?wb=Manual`, `mwb`/`tint`,
`/ctrl/af`, `lens_zoom=in|out|stop`, `lens_focus_pos`, `/ctrl/rec?action=start|stop`, and a websocket on port 81. Iris/shutter/ND/tally are not on that page.
The doc repo has **no license file** (GitHub API `license: null`), so link to it rather than copying it.
https://github.com/imaginevision/Z-Camera-Doc/blob/master/E2/protocol/http/http.md

### 2.6 VISCA over IP (already in HongMix)

Sony FR7 list v3.00 (read here, link in 2.1): UDP **52381**. CCU commands with set **and** inquiry: ND (preset/variable/auto/clear),
iris up/down/auto, AGC, auto shutter, AE level, backlight, WB mode (ATW/Memory A/Preset) + WB SET, **R gain, B gain, color temp,
tint, offset color/tint**, **master black, R black, B black**, detail on/off, tally red (`8x 01 7E 01 0A 00 0p FF`), and a direct menu.
The classic SRG/BRC set (`CAM_Iris`, `CAM_Gain`, `CAM_Shutter`, `CAM_RGain/BGain`) is in the BRC-X400 command list, which I could not
download (sony.net returned HTML instead of the PDF), so exact bytes for those models are **unconfirmed here**. Model-specific `7E`
commands differ between cameras. Feature-detect with inquiries and gray out what a camera does not answer, as Middle Control does
(VISCA page above).

## 3. Operator UI conventions

| Element | Convention | Source |
|---|---|---|
| Iris / master black | One joystick: push/pull = iris, twist ring = master black. A **coarse** button reduces the range. Iris readout on or near the stick. | https://www.blackmagicdesign.com/products/atemsdi/cameracontrol , https://www.skaarhoj.com/product/rcp-pro , Sony RCP-1000 series brochure https://www.adorama.com/col/productManuals/SORCP1501.pdf |
| Scene row | Master gain, ND, WB, shutter, color bars, scene save/recall at the top of each strip. | ATEM camera control page |
| Paint | Separate R/G/B controls for **white (gain)** and **black (pedestal)**. Cyanview shows R and B by default, with G in Paint > White/Black. The deeper paint menus hold detail, knee, black gamma, matrix. | ATEM page. Cyanview docs https://support.cyanview.com/docs/Manuals/RCP/RCPUI/RCPGeneral (search excerpt) |
| Camera select | 8 select buttons on a Skaarhoj RCP Pro. A Cyanview RCP-J can lock to one camera or follow the switcher's selection. | Skaarhoj page. Cyanview search excerpt |
| Tally | The camera number turns **red when on air**. Program red, preview green. Tally comes in from the switcher, TSL or GPIO. | ATEM page. https://www.cyanview.com/ |
| Call | A call button flashes the camera's tally to get the operator's attention. Sony panels have call sounds. | ATEM page. Sony brochure |
| Preview | Pressing the joystick or a PREVIEW button sends that camera to the shading/preview monitor (router touch-down). | Skaarhoj page. ATEM page. https://www.cyanview.com/ |
| Lock / safety | Lock iris + master black separately, then lock the whole panel once cameras are matched. Sony "panel active" decides which panel may operate. Guard frames around critical buttons. Middle Control asks for confirmation before "Stop All" after 30 s of recording and explains grayed-out controls. | ATEM page. Sony brochure. Middle Things changelog |
| Multiview overlay | The ATEM multiview has optional labels and audio meters, with red/green tally. Middle Control's multiview shows false color, zebra, peaking, scopes and LUTs (Newsshooter, not primary). A standard *per-camera CCU readout* on the multiview (iris/gain/shutter text) is **unconfirmed** as a convention. | https://www.blackmagicdesign.com/developer/products/atem/techspecs/W-APS-23 , Newsshooter article |

## 4. Recommendation for HongMix

**Build first (no hardware decision, no license, public specs):**
1. **VISCA CCU layer** on top of the existing PTZ code: iris, AGC/gain, shutter, WB + R/B gain, master/R/B black, ND, detail, tally,
   with inquiries polled for readback. It covers Sony SRG/BRC/FR7/AM7, BirdDog, PTZOptics and Telycam that we already reach.
2. **Panasonic AW HTTP/CGI**: a public PDF, plain HTTP, has paint (R/B gain, RGB pedestal) and push notifications. It also covers the AG-CX350 path.
3. **Blackmagic REST + websocket**: public spec, JSON, full CCU including lift/gamma/gain. Then **Blackmagic BLE** through CoreBluetooth
   for Pocket/URSA bodies, which reuses the SDI message encoder and needs no APC-R.
4. **Z CAM HTTP**: a small, public API.

UI: one strip per camera with the joystick-style iris/black control, scene row, R/B white/black paint. Lock iris/black per camera.
Show a red "ON AIR" header taken from HongMix's own program bus, and make changes on an on-air camera a deliberate act (e.g. hold-to-adjust or a warning).
Add a call button that blinks tally, and a "preview" action that puts that input on our preview bus.

**Needs the owner's decision:**
- **Sony Camera Remote SDK** (Alpha/FX/Burano): free and allowed in a sold app if the binary ships inside the app, but the SDK must not be
  committed to the public repo. That needs an SDK application to Sony and a private build step. Apple Silicon support needs checking after download.
- **Canon XC / CCAPI**: developer-programme registration (legal entity) and probably confidential specs. That is a conflict with public source until Canon confirms otherwise.
- **Blackmagic SDI control without an ATEM**: needs a DeckLink output and confirmation that custom VANC works. With an ATEM, the ATEM SDK EULA applies.
- **Hardware to test**: at least one Blackmagic REST camera, one Panasonic AW, and one Sony body. Lumix/LUMIX SDK and Nikon: no usable public protocol found.
