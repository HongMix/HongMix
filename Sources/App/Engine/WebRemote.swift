import Foundation
import CoreVideo
import Network
import ImageIO
import UniformTypeIdentifiers

/// Web remote (`/`) and camera tally (`/tally`) served by the HTTP API (port 8088), plus the small JSON
/// states they poll (`/remote.json`, `/tally.json`). The remote is the switcher moved into a browser: the
/// same PREVIEW · transition column · PROGRAM · input tiles · Audio Mixer layout and labels as the app,
/// re-arranged for laptop / iPad / phone widths (page: `WebRemotePage.swift`).
///
/// Access: both need remote control on (Settings › Network). The tally page and `/tally.json` are
/// view-only and are served without the HTTP password (IP rules still apply), so camera operators
/// can see their light without being able to switch; everything else asks for the password if one is set.
enum WebRemote {
    /// Paths served without the HTTP password (read-only tally).
    static let publicPaths: Set<String> = ["/tally", "/tally/", "/tally.txt", "/tally.json"]
    /// Open without the password: the tally, unless it is switched off (Settings › Web server) — then /tally.json
    /// (which the web remote also reads) needs the password like the rest — 2.8.5.
    /// The tally is open unless it is switched off. 2.8.10: the home-screen app files (manifest, icons) are always open —
    /// a browser fetches them without credentials, and they hold no state, names or addresses.
    static func isPublic(_ p: String) -> Bool { appAssetPaths.contains(p) || (publicPaths.contains(p) && WebFeature.tally.isOn) }

    // MARK: JSON states

    private static func num(_ d: Double, _ scale: Double = 1000) -> Double {
        d.isFinite ? (d * scale).rounded() / scale : 0
    }

    static func json(_ obj: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    /// Number of the input on each overlay channel while it is on air (0 = off).
    private static func overlays(_ e: SwitcherEngine) -> [Int] {
        (0..<SwitcherEngine.overlayCount).map { e.overlayOn[$0] ? e.number(ofID: e.overlayIDs[$0]) : 0 }
    }

    /// Everything the remote page shows (no file paths, addresses or keys).
    static func remoteState(_ e: SwitcherEngine) -> String {
        var inputs: [[String: Any]] = []
        for (k, i) in e.inputs.enumerated() {
            let m = e.audioMixer.meter(for: i.id)
            var d: [String: Any] = [
                "n": k + 1, "title": i.name, "type": APIProcessor.typeName(i.kind), "tally": e.tally(of: i),
                "muted": i.muted, "volume": safeInt(Double(i.volume * 100).rounded()),
                "m1": num(Double(m.0)), "m2": num(Double(m.1)),
                "audio": !(i.kind == .color || i.kind == .image || i.kind == .title),
            ]
            if i.supportsTransport {
                d["media"] = true
                d["playing"] = i.playing
                d["loop"] = i.looping
                d["pos"] = num(i.position, 10)
                d["dur"] = num(i.duration, 10)
            }
            if let deck = i as? SlideDeckInput {  // PDF / PowerPoint / Photos: 1-based slide, count (2.3.3)
                d["slide"] = deck.count > 0 ? deck.currentIndex + 1 : 0
                d["slides"] = deck.count
            }
            if let t = i as? TitleInput {
                let doc = t.document
                d["fields"] = doc.fields.filter { $0.kind == .text && ($0.mode == .plain || $0.mode == .ticker) }
                    .map { ["name": $0.id, "text": t.displayText($0)] }
                d["presets"] = doc.presets.count
                d["preset"] = doc.selectedPreset
                if doc.fields.contains(where: { $0.kind == .text && $0.mode == .countdown }) {
                    let c = t.countdownStatus
                    d["cd"] = num(c.remaining, 10)
                    d["cdRun"] = c.running && !c.paused
                }
            }
            inputs.append(d)
        }
        func uptime(_ kinds: [OutputKind]) -> Double? {
            let up = e.outputs.filter { kinds.contains($0.config.kind) && $0.running && $0.health != .failing }
                .compactMap(\.uptime)
            return up.max()
        }
        var srt: [[String: Any]] = []
        for (k, i) in e.inputs.enumerated() {
            guard let s = (i as? FFmpegInput)?.srtStats() else { continue }
            let link = e.srtMonitor.links.first { $0.id == "in:\(i.id)" }
            srt.append(["n": k + 1, "connected": s.connected, "rtt": num(s.rttMs, 10),
                        "loss": num(s.lossPercent, 100), "drops": link?.recentDrops ?? 0])
        }
        let master = e.busSettings[0]
        let mm = e.audioMixer.busMeter(0)
        let bank: [[String: Any]] = (0..<SwitcherEngine.overlayCount).map { c in
            ["on": e.overlayOn[c], "n": e.number(ofID: e.overlayIDs[c])]
        }
        var s: [String: Any] = [
            "format": e.apiFormatName, "formatLabel": e.formatLabel, "fps": num(e.format.fps, 100),
            "active": e.number(ofID: e.programID), "preview": e.number(ofID: e.previewID),
            "overlays": overlays(e), "bank": bank, "ftb": e.ftbOn, "tbar": num(e.tbar),
            "transitioning": e.transitioning,
            "trans": e.transitionSlots.map { ["effect": $0.type.label, "duration": $0.durationMs] },
            "renderMs": num(e.renderMs, 10), "renderMax": num(e.renderMsPeak, 10),
            "dropped": e.droppedTicks, "srt": srt, "inputs": inputs,
            "master": ["volume": safeInt(Double(master.volume * 100).rounded()), "muted": master.muted,
                       "m1": num(Double(mm.0)), "m2": num(Double(mm.1))],
        ]
        for (key, kinds) in [("stream", [OutputKind.stream]), ("record", [.record]), ("external", OutputKind.external)] {
            let has = e.outputs.contains { kinds.contains($0.config.kind) }
            if let up = uptime(kinds) { s[key] = ["on": true, "sec": Int(up), "has": has] } else { s[key] = ["on": false, "sec": 0, "has": has] }
        }
        return json(s)
    }

    /// Tally only: numbers, names, on air / preview. Thumbnails are offered only when no password is set
    /// (`/thumb` asks for it, and a password prompt for a picture would confuse the camera operator).
    static func tallyState(_ e: SwitcherEngine) -> String {
        let inputs: [[String: Any]] = e.inputs.enumerated().map { k, i in
            ["n": k + 1, "title": i.name, "tally": e.tally(of: i)]
        }
        return json(["active": e.number(ofID: e.programID), "preview": e.number(ofID: e.previewID),
                     "overlays": overlays(e), "inputs": inputs,
                     // /thumb answers other devices only with no password and "same network" (not "links only") — 2.8.5
                     "thumbs": APIAccess.password.isEmpty && APIAccess.mode == "lan"])
    }

    /// Picture for `/thumb`: `source=program` (the mixed output, overlays included), `source=preview`
    /// (composed preview, or the preview input), or `input=n`. Main thread.
    static func thumbBuffer(_ q: [String: String], _ e: SwitcherEngine) -> CVPixelBuffer? {
        switch q["source"]?.lowercased() {
        case "program", "output":
            return e.programSlot.latest()
        case "preview":
            if e.previewComposed, let pb = e.previewSlot.latest() { return pb }
            return e.input(withID: e.previewID)?.currentFrame()
        default:
            return APIProcessor.resolveInput(q["input"], e)?.currentFrame()
        }
    }

    // MARK: Pages

    /// Korean text and its translations, in the order of AppLanguage. The page switches language itself, so it
    /// gets all; checked by scripts/check-i18n.py like L().
    static func WL(_ ko: String) -> [String] { AppLanguage.allCases.map { $0.text(ko) } }

    static var appLang: String { AppLanguage.current.rawValue }
    /// The page's language menu, each language by its own name.
    private static var langOptions: String {
        AppLanguage.allCases.map { "<option value=\"\($0.rawValue)\">\($0 == .ko ? "한국어" : $0.label)</option>" }.joined()
    }

    static func fill(_ page: String, _ strings: [String: [String]]) -> String {
        let t = json(strings).replacingOccurrences(of: "</", with: "<\\/")
        return page.replacingOccurrences(of: "__LANG__", with: appLang).replacingOccurrences(of: "__LANGOPTS__", with: langOptions)
            .replacingOccurrences(of: "__LANGS__", with: json(AppLanguage.allCases.map(\.rawValue))).replacingOccurrences(of: "__T__", with: t)
            .replacingOccurrences(of: "/*__PUSHJS__*/", with: pushJS.replacingOccurrences(of: "__PUSHON__", with: WebEvents.enabled ? "true" : "false"))
            .replacingOccurrences(of: "<!--__WAKE__-->", with: wakeJS)
    }

    /// 2.8.10: push updates (Settings › Web server, option, off by default). `hmPush(page, onData)` keeps an EventSource
    /// open while the option is on; `pushLive` is true while it delivers, and the page polls whenever it is false.
    /// Any error, or 3 s without a message or the 1-s ping → closed, `onLost` (shows the lost state), polling again, retried after 2 s … 60 s.
    private static let pushJS = #"""
const PUSH=__PUSHON__;let pushLive=false;
function hmPush(page,onData,onLost){if(!PUSH||!window.EventSource)return;let es=null,wait=2000,last=0,dog=null;
 function down(){if(!es)return;es.close();es=null;const was=pushLive;pushLive=false;clearInterval(dog);if(was&&onLost)onLost();setTimeout(up,wait);wait=Math.min(wait*2,60000)}
 function up(){es=new EventSource('/events?page='+page);last=Date.now();
  es.onmessage=e=>{last=Date.now();let s;try{s=JSON.parse(e.data)}catch(_){return}pushLive=true;wait=2000;onData(s)};
  es.addEventListener('ping',()=>{last=Date.now()});es.onerror=down;dog=setInterval(()=>{if(Date.now()-last>3000)down()},500)}
 up()}
"""#

    /// 2.8.10: keeps a phone screen on for the link pages (the tally's own code, without its tap hint): the Wake Lock
    /// where the browser has it (https / localhost), else the muted 1-px clip, started by the first tap; asked again
    /// when the page comes back. Nothing happens where neither works.
    private static var wakeJS: String {
        #"""
<script>(()=>{let l=null,v=null;
function vid(){if(!v){v=document.createElement('video');v.setAttribute('playsinline','');v.setAttribute('muted','');v.muted=true;v.loop=true;
 v.src='data:video/mp4;base64,__NOSLEEP__';v.style.cssText='position:fixed;left:0;top:0;width:1px;height:1px;opacity:.01;pointer-events:none';
 v.addEventListener('timeupdate',()=>{if(v.currentTime>0.5)v.currentTime=Math.random()*0.5});document.body.appendChild(v)}
 const p=v.play();if(p&&p.catch)p.catch(()=>{})}
function keep(){if(document.hidden)return;if(navigator.wakeLock&&window.isSecureContext){if(l&&!l.released)return;navigator.wakeLock.request('screen').then(x=>{l=x}).catch(vid)}else vid()}
document.addEventListener('visibilitychange',keep);document.addEventListener('pointerdown',keep,{passive:true});keep()})();</script>
"""#.replacingOccurrences(of: "__NOSLEEP__", with: noSleepVideo)
    }

    static func tallyPage() -> String {
        fill(tallyHTML, [
            "pick": WL("탤리 — 입력 선택"), "loading": WL("불러오는 중…"), "change": WL("입력 바꾸기"),
            "none": WL("(없음)"), "lost": WL("연결 끊김"),
            "tap": WL("화면이 꺼지지 않게 하려면 한 번 탭하세요"),
            "fx": WL("진동·깜빡임"),
        ]).replacingOccurrences(of: "__NOSLEEP__", with: noSleepVideo)
    }

    private static let tallyHTML = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,user-scalable=no,viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes"><meta name="theme-color" content="#111111"><link rel="manifest" href="/manifest.webmanifest?page=tally">
<link rel="icon" href="/icon-192.png"><link rel="apple-touch-icon" href="/apple-touch-icon.png">
<title>HongMix Tally</title>
<style>
:root{color-scheme:dark}button{touch-action:manipulation}@media(pointer:coarse){input,textarea,select{font-size:16px}}
html,body{margin:0;height:100%;background:#111;color:#fff;font:600 18px -apple-system,system-ui,sans-serif}
#pick{padding:16px}#pick h1{font-size:18px;color:#aaa;display:flex;justify-content:space-between;align-items:center}
#lg{font-size:14px;background:#2a2a2e;color:#ddd;border:0;border-radius:8px;padding:6px 10px}
#pick .in{display:flex;align-items:center;gap:14px;width:100%;margin:8px 0;padding:12px;font-size:20px;border-radius:12px;border:0;background:#2a2a2e;color:#fff;text-align:left}#pick .in{overflow-wrap:anywhere;min-width:0}#pick .in img{flex:none}
#pick img{flex:none;width:120px;aspect-ratio:16/9;object-fit:contain;background:#000;border-radius:6px}
#light{display:none;position:fixed;inset:0;align-items:center;justify-content:center;flex-direction:column;transition:background .08s}
#num{font-size:30vw;font-weight:800;line-height:1}#name{font-size:6vw;opacity:.85;margin-top:2vh;padding:0 4vw;text-align:center}
#state{position:fixed;top:3vh;font-size:5vw;letter-spacing:.2em}
#back{position:fixed;bottom:3vh;font-size:14px;opacity:.6;background:none;border:0;color:#fff}
#tap{display:none;position:fixed;bottom:9vh;font-size:14px;opacity:.75;padding:0 6vw;text-align:center}
.pgm{background:#d01818}.pvw{background:#14a83a}.off{background:#141414}
#fxb{position:fixed;top:calc(3vh + 8vw + 8px);right:3vw;white-space:nowrap;font-size:13px;background:rgba(0,0,0,.25);color:#fff;border:0;border-radius:8px;padding:6px 10px}#fxb.no{opacity:.45;text-decoration:line-through}
.pgm.fx{animation:fxr .6s steps(1) 1}.pvw.fx{animation:fxg .35s ease-out 1}
@keyframes fxr{0%,34%,68%{background:#ff4a4a}17%,51%,85%{background:#3a0000}}@keyframes fxg{0%{background:#7dff9a}100%{background:#14a83a}}
</style></head><body>
<div id="pick"><h1><span id="h"></span><select id="lg" aria-label="language">__LANGOPTS__</select></h1><div id="list"></div></div>
<div id="light"><div id="state"></div><div id="num"></div><div id="name"></div><div id="tap"></div><button id="back"></button><button id="fxb"></button></div>
<script>
const T=__T__;
const $=id=>document.getElementById(id);
function ls(k,v){try{if(v===undefined)return localStorage.getItem(k);localStorage.setItem(k,v)}catch(e){return null}}
let lang=ls('hmLang')||document.documentElement.lang;
const t=k=>T[k][__LANGS__.indexOf(lang)]||T[k][1];
function texts(){document.documentElement.lang=lang;$('h').textContent=t('pick');$('back').textContent=t('change');$('fxb').textContent=t('fx');$('fxb').className=fxOn?'':'no';$('tap').textContent=t('tap');$('lg').value=lang;if(!sig)$('list').textContent=t('loading')}
let sel=+(new URLSearchParams(location.search).get('input')||ls('bmTally')||0),lock=null,vid=null,sig='';
// 2.8.10: flash + vibrate when this camera goes to Program / Preview (only on a change), switch on the light screen
let fxOn=ls('hmTallyFx')!=='0',prevK=-1;
$('fxb').onclick=e=>{e.stopPropagation();fxOn=!fxOn;ls('hmTallyFx',fxOn?'1':'0');texts()};
function fx(k){if(!fxOn||(k!=1&&k!=2))return;const l=$('light');l.classList.remove('fx');void l.offsetWidth;l.classList.add('fx');
 if(navigator.vibrate)try{navigator.vibrate(k==1?[200,100,200]:80)}catch(e){}}
$('light').addEventListener('animationend',()=>$('light').classList.remove('fx'));
$('lg').onchange=()=>{lang=$('lg').value;ls('hmLang',lang);texts();sig='';tick()};
function fallback(){if(!vid){vid=document.createElement('video');vid.setAttribute('playsinline','');vid.setAttribute('muted','');vid.muted=true;vid.loop=true;
 vid.src='data:video/mp4;base64,__NOSLEEP__';vid.style.cssText='position:fixed;left:0;top:0;width:1px;height:1px;opacity:.01;pointer-events:none';
 vid.addEventListener('timeupdate',()=>{if(vid.currentTime>0.5)vid.currentTime=Math.random()*0.5});document.body.appendChild(vid)}
 const p=vid.play();if(p&&p.then)p.then(()=>{$('tap').style.display='none'}).catch(()=>{$('tap').style.display='block'})}
function keepAwake(){if(!sel)return;if(navigator.wakeLock&&window.isSecureContext){if(lock&&!lock.released)return;navigator.wakeLock.request('screen').then(l=>{lock=l;$('tap').style.display='none'}).catch(fallback)}else fallback()}
function sleepOK(){if(lock){lock.release().catch(()=>{});lock=null}if(vid)vid.pause();$('tap').style.display='none'}
function choose(n){sel=n;ls('bmTally',n);sig='';prevK=-1;$('pick').style.display=n?'none':'block';$('light').style.display=n?'flex':'none';if(n)keepAwake();else sleepOK();tick()}
$('back').onclick=e=>{e.stopPropagation();choose(0)};$('light').onclick=keepAwake;
document.addEventListener('visibilitychange',()=>{if(!document.hidden)keepAwake()});
// one request at a time, 2-s timeout: an old reply can never overwrite a newer light, a dead link shows 'lost'
let ticking=false;function tick(){if(ticking)return;ticking=true;const c=new AbortController(),tm=setTimeout(()=>c.abort(),2000);
 fetch('/tally.json',{cache:'no-store',signal:c.signal}).then(r=>{if(!r.ok)throw 0;return r.json()}).then(s=>{if(!pushLive)apply(s)})
 .catch(()=>{if(pushLive)return;$('state').textContent=t('lost');$('light').className='off';prevK=-1;if(!sel)$('h').textContent=t('lost')}).finally(()=>{clearTimeout(tm);ticking=false})}
function apply(s){if(!sel)$('h').textContent=t('pick');
 if(!sel){const s2=s.inputs.map(i=>i.n+'\u0001'+i.title).join('\u0002')+s.thumbs+lang;if(s2==sig)return;sig=s2;const l=$('list');l.innerHTML='';
  s.inputs.forEach(i=>{const b=document.createElement('button');b.className='in';if(s.thumbs){const im=document.createElement('img');im.alt='';im.onerror=()=>im.style.visibility='hidden';im.src='/thumb?input='+i.n+'&width=240&t='+Date.now();b.appendChild(im)}
   b.appendChild(document.createTextNode(i.n+'. '+i.title));b.onclick=()=>choose(i.n);l.appendChild(b)});return}
 const me=s.inputs.find(i=>i.n==sel),k=me?me.tally:0,cls=k==1?'pgm':k==2?'pvw':'off';
 if(k!==prevK){$('light').className=cls;if(prevK>=0)fx(k);prevK=k}$('state').textContent=k==1?'ON AIR':k==2?'PREVIEW':'';
 $('num').textContent=sel;$('name').textContent=me?me.title:t('none');
}
/*__PUSHJS__*/
texts();choose(sel);setInterval(()=>{if(!pushLive)tick()},250);hmPush('tally',apply,()=>tick());
</script></body></html>
"""#

    /// 2-second 64×64 black H.264 clip, played muted and inline to keep the phone screen on where the
    /// Wake Lock API isn't available (plain http on the LAN is not a "secure context").
    private static let noSleepVideo = "AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAM0bW9vdgAAAGxtdmhkAAAAAAAAAAAAAAAAAAAD6AAAB9AAAQAAAQAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAl90cmFrAAAAXHRraGQAAAADAAAAAAAAAAAAAAABAAAAAAAAB9AAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAEAAAABAAAAAAAAkZWR0cwAAABxlbHN0AAAAAAAAAAEAAAfQAAAAAAABAAAAAAHXbWRpYQAAACBtZGhkAAAAAAAAAAAAAAAAAABAAAAAgABVxAAAAAAALWhkbHIAAAAAAAAAAHZpZGUAAAAAAAAAAAAAAABWaWRlb0hhbmRsZXIAAAABgm1pbmYAAAAUdm1oZAAAAAEAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAAUJzdGJsAAAAwnN0c2QAAAAAAAAAAQAAALJhdmMxAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAEAAQABIAAAASAAAAAAAAAABFExhdmM2My4xLjEwMiBsaWJ4MjY0AAAAAAAAAAAAAAAAGP//AAAAOGF2Y0MBZAAK/+EAGmdkAAqscgREJsBEAAADAAQAAAMACDxIlhGAAQAHaOhDjxMhMP34+AAAAAAQcGFzcAAAAAEAAAABAAAAFGJ0cnQAAAAAAAALtAAAAAAAAAAYc3R0cwAAAAAAAAABAAAAAgAAQAAAAAAUc3RzcwAAAAAAAAABAAAAAQAAABxzdHNjAAAAAAAAAAEAAAABAAAAAgAAAAEAAAAcc3RzegAAAAAAAAAAAAAAAgAAAtwAAAARAAAAFHN0Y28AAAAAAAAAAQAAA2QAAABhdWR0YQAAAFltZXRhAAAAAAAAACFoZGxyAAAAAAAAAABtZGlyYXBwbAAAAAAAAAAAAAAAACxpbHN0AAAAJKl0b28AAAAcZGF0YQAAAAEAAAAATGF2ZjYzLjEuMTAyAAAACGZyZWUAAAL1bWRhdAAAArEGBf//rdxF6b3m2Ui3lizYINkj7u94MjY0IC0gY29yZSAxNjUgcjMyMjIgYjM1NjA1YSAtIEguMjY0L01QRUctNCBBVkMgY29kZWMgLSBDb3B5bGVmdCAyMDAzLTIwMjUgLSBodHRwOi8vd3d3LnZpZGVvbGFuLm9yZy94MjY0Lmh0bWwgLSBvcHRpb25zOiBjYWJhYz0xIHJlZj0xNiBkZWJsb2NrPTE6LTM6LTMgYW5hbHlzZT0weDM6MHgxMzMgbWU9dW1oIHN1Ym1lPTEwIHBzeT0xIHBzeV9yZD0yLjAwOjAuNzAgbWl4ZWRfcmVmPTEgbWVfcmFuZ2U9MjQgY2hyb21hX21lPTEgdHJlbGxpcz0yIDh4OGRjdD0xIGNxbT0wIGRlYWR6b25lPTIxLDExIGZhc3RfcHNraXA9MSBjaHJvbWFfcXBfb2Zmc2V0PS00IHRocmVhZHM9MiBsb29rYWhlYWRfdGhyZWFkcz0xIHNsaWNlZF90aHJlYWRzPTAgbnI9MCBkZWNpbWF0ZT0xIGludGVybGFjZWQ9MCBibHVyYXlfY29tcGF0PTAgY29uc3RyYWluZWRfaW50cmE9MCBiZnJhbWVzPTggYl9weXJhbWlkPTIgYl9hZGFwdD0yIGJfYmlhcz0wIGRpcmVjdD0zIHdlaWdodGI9MSBvcGVuX2dvcD0wIHdlaWdodHA9MiBrZXlpbnQ9MjUwIGtleWludF9taW49MSBzY2VuZWN1dD00MCBpbnRyYV9yZWZyZXNoPTAgcmNfbG9va2FoZWFkPTYwIHJjPWNyZiBtYnRyZWU9MSBjcmY9MjMuMCBxY29tcD0wLjYwIHFwbWluPTAgcXBtYXg9NjkgcXBzdGVwPTQgaXBfcmF0aW89MS40MCBhcT0xOjEuMjAAgAAAACNliIEAAvnP/vfUt8yy7gcitguo96KcjIHuDBlRonyBvXtGzQAAAA1BmggtiC+c//7apqNA"
}

// MARK: - Push updates (2.8.10)

/// 2.8.10: Server-Sent Events for the web remote and the tally — an option in Settings › Web server, off by default
/// (off = the pages poll as before, and they fall back to polling on any error). The page keeps one
/// `GET /events?page=remote|tally` open; a 100-ms timer on this hub's own queue asks the main thread once per page kind
/// (however many phones) for the same JSON the page would poll, and sends it only where it changed (the remote at most
/// every 300 ms, like its polling), plus a "ping" event every 1 s so a page can tell a dead link within 3 s.
/// Safety: NWConnection sends are asynchronous, so an open connection never blocks the HTTP queue; nothing here runs on
/// the render or audio threads; at most `maxClients` connections (more get 503 and keep polling); a phone still busy with
/// the last message is skipped, one stuck for 8 s (left the Wi-Fi) or any send/receive error closes it. Access is checked
/// by HTTPAPIServer exactly as for the JSON path of that page (`jsonPath`).
final class WebEvents {
    static let shared = WebEvents()
    static let enabledKey = "webPushUpdates"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static let maxClients = 32
    /// The JSON each page would poll: the access rules of that path apply to its push connection.
    static func jsonPath(_ page: String) -> String? { ["remote": "/remote.json", "tally": "/tally.json"][page] }

    private let queue = DispatchQueue(label: "HongMix.webevents", qos: .utility)
    private final class Client {
        let conn: NWConnection, page: String
        let access: String                                       // accessSignature() when it was let in
        var last = "", busy = false, busySince: TimeInterval = 0, wrote: TimeInterval = 0, acked: TimeInterval = 0
        init(_ c: NWConnection, _ p: String, _ a: String) { conn = c; page = p; access = a; acked = WebEvents.now }
    }
    private var clients: [ObjectIdentifier: Client] = [:]   // queue
    private var timer: DispatchSourceTimer?                  // queue
    private var computing = false, remoteAt: TimeInterval = 0
    private weak var engine: SwitcherEngine?

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Everything the access check at open depended on (remote control, mode, password, IP list, tally page, web-page
    /// option): when any of it changes, every push connection is closed and the page re-opens it through the full check.
    static func accessSignature() -> String {
        [String(APIAccess.enabled), APIAccess.mode, APIAccess.password, APIAccess.allowed.joined(separator: ","),
         String(WebFeature.tally.isOn), String(APIAccess.webPages)].joined(separator: "\u{1}")
    }

    func attach(_ conn: NWConnection, page: String, engine e: SwitcherEngine) {
        let access = Self.accessSignature()   // as the HTTP server just checked it
        queue.async {
            guard Self.enabled, self.clients.count < Self.maxClients,
                  APIRules.liveAllowed(peer: APIAccess.host(of: conn) ?? "?", open: self.clients.values.map { APIAccess.host(of: $0.conn) ?? "?" }) else {
                let body = "push updates unavailable"
                conn.send(content: Data("HTTP/1.1 503 Service Unavailable\r\nContent-Type: text/plain\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8),
                          completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            self.engine = e
            let c = Client(conn, page, access)
            let id = ObjectIdentifier(c)
            self.clients[id] = c
            conn.stateUpdateHandler = { [weak self] st in
                switch st {
                case .failed, .cancelled: self?.queue.async { self?.drop(id) }
                default: break
                }
            }
            self.write(c, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-store\r\n"
                + "X-Accel-Buffering: no\r\nConnection: close\r\n\r\nretry: 5000\n\n")
            self.watchClose(c, id)
            self.startTimer()
        }
    }

    /// The browser closing the page ends the TCP connection: notice it (the page never sends anything else).
    private func watchClose(_ c: Client, _ id: ObjectIdentifier) {
        c.conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, done, err in
            if done || err != nil { c.conn.cancel(); self?.queue.async { self?.drop(id) } }
            else { self?.watchClose(c, id) }
        }
    }

    private func write(_ c: Client, _ text: String) {
        c.busy = true
        c.busySince = Self.now
        c.wrote = c.busySince
        c.conn.send(content: Data(text.utf8), completion: .contentProcessed { [weak self] err in
            self?.queue.async {
                c.busy = false
                if err == nil { c.acked = Self.now }
                if err != nil { c.conn.cancel(); self?.drop(ObjectIdentifier(c)) }
            }
        })
    }

    private func drop(_ id: ObjectIdentifier) {
        guard clients.removeValue(forKey: id) != nil else { return }
        if clients.isEmpty { timer?.cancel(); timer = nil }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(10))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func tick() {
        let now = Self.now
        // option or remote control switched off: close every push connection (the pages go back to polling)
        guard Self.enabled, APIAccess.enabled, let e = engine else {
            for (id, c) in clients { c.conn.forceCancel(); drop(id) }
            return
        }
        // access re-checked every tick: settings changed since the page was let in, or this address no longer allowed
        // (IP list / mode) or no longer allowed this page → closed
        let access = Self.accessSignature()
        for (id, c) in clients {
            let jp = Self.jsonPath(c.page) ?? "/events"
            if c.access != access || !APIAccess.permits(c.conn) || !(APIAccess.fullAccess(c.conn) || APIAccess.isLinkPath(jp)) {
                c.conn.forceCancel(); drop(id)
            }
        }
        // no send completed for 15 s (pings go out every second): a dead phone, free its slot
        for (id, c) in clients where now - c.acked > 15 { c.conn.forceCancel(); drop(id) }
        for (id, c) in clients where c.busy && now - c.busySince > 8 { c.conn.forceCancel(); drop(id) }   // stuck: gone without closing
        for c in clients.values where !c.busy && now - c.wrote >= 1 { write(c, "event: ping\ndata: \n\n") }
        guard !computing else { return }
        let pages = Set(clients.values.filter { !$0.busy && ($0.page != "remote" || now - remoteAt >= 0.3) }.map(\.page))
        guard !pages.isEmpty else { return }
        computing = true
        DispatchQueue.main.async { [weak self] in
            var out: [String: String] = [:]
            if pages.contains("remote") { out["remote"] = WebRemote.remoteState(e) }
            if pages.contains("tally") { out["tally"] = WebRemote.tallyState(e) }
            self?.queue.async {
                guard let self = self else { return }
                self.computing = false
                if out["remote"] != nil { self.remoteAt = now }
                for c in self.clients.values where !c.busy {
                    guard let j = out[c.page], j != c.last else { continue }
                    c.last = j
                    self.write(c, "data: \(j)\n\n")   // JSONSerialization never writes a raw newline
                }
            }
        }
    }
}

// MARK: - Home-screen app (2.8.10)

extension WebRemote {
    /// Served without the password (see `isPublic`): no state in them.
    static let appAssetPaths: Set<String> = ["/manifest.webmanifest", "/icon-192.png", "/icon-512.png", "/apple-touch-icon.png"]

    /// `/manifest.webmanifest?page=remote|tally` — Android / Chrome "Add to Home screen" opens the page as its own app.
    static func manifest(_ q: [String: String]) -> String {
        let tally = (q["page"] ?? "").lowercased() == "tally"
        let icons: [[String: String]] = [
            ["src": "/icon-192.png", "sizes": "192x192", "type": "image/png", "purpose": "any"],
            ["src": "/icon-512.png", "sizes": "512x512", "type": "image/png", "purpose": "any"],
        ]
        return json([
            "id": tally ? "/tally" : "/", "name": tally ? "HongMix Tally" : "HongMix Remote", "short_name": tally ? "Tally" : "HongMix",
            "start_url": tally ? "/tally" : "/", "scope": "/", "display": "standalone",
            "background_color": tally ? "#111111" : "#0d0d10", "theme_color": tally ? "#111111" : "#0d0d10", "icons": icons,
        ] as [String: Any])
    }

    /// Pixel size of an icon path, nil = not an icon.
    static func iconSize(_ path: String) -> Int? {
        ["/icon-192.png": 192, "/icon-512.png": 512, "/apple-touch-icon.png": 180][path]
    }

    private static let iconLock = NSLock()
    nonisolated(unsafe) private static var iconCache: [Int: Data] = [:]

    /// PNG of the app icon (Resources/AppIcon.icns in the bundle) at `size`, made once per size with ImageIO
    /// (thread-safe, no AppKit) and cached; a plain drawn icon when the .icns can't be read. Call off the main thread.
    static func icon(_ size: Int) -> Data? {
        iconLock.lock(); defer { iconLock.unlock() }
        if let d = iconCache[size] { return d }
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let r = CGRect(x: 0, y: 0, width: size, height: size)
        ctx.interpolationQuality = .high
        if let src = appIconImage() {
            ctx.draw(src, in: r)
        } else {
            ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.063, alpha: 1)); ctx.fill(r)
            let d = CGFloat(size) * 0.22, y = CGFloat(size) / 2 - d / 2
            ctx.setFillColor(CGColor(red: 0.18, green: 0.75, blue: 0.29, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: CGFloat(size) * 0.25, y: y, width: d, height: d))
            ctx.setFillColor(CGColor(red: 0.9, green: 0.22, blue: 0.23, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: CGFloat(size) * 0.53, y: y, width: d, height: d))
        }
        guard let img = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, nil)
        guard CGImageDestinationFinalize(dst) else { return nil }
        let d = out as Data
        iconCache[size] = d
        return d
    }

    /// The largest picture in the bundled AppIcon.icns (or AppIcon.png when a build copies it).
    private static func appIconImage() -> CGImage? {
        let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") ?? Bundle.main.url(forResource: "AppIcon", withExtension: "png")
        guard let url, let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var best: CGImage?
        for i in 0..<CGImageSourceGetCount(src) {
            guard let im = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            if best == nil || im.width > best!.width { best = im }
        }
        return best
    }

    /// Option (Settings › Web server, off): REC / STREAM / EXTERNAL / FTB on the web remote need a 1-s press-and-hold
    /// instead of the confirm dialog (off = the dialogs, as before).
    static let holdDangerKey = "webHoldDanger"
    static var holdDanger: Bool { UserDefaults.standard.bool(forKey: holdDangerKey) }
}

// MARK: - Other web-remote devices (2.8.10)

/// Which web remotes are open right now, for the status badge ("다른 기기 N대 연결 중 · 방금 다른 기기에서 조작").
/// A page sends its own random token (X-HongMix-Client, kept in its localStorage); the server keeps at most
/// `maxClients` tokens in memory with a small number ("기기 2"), when each was last seen and last sent a command.
/// Nothing is saved, no addresses are kept or shown. Tiny lock-held updates on the HTTP queue only.
final class RemoteClients: @unchecked Sendable {
    static let shared = RemoteClients()
    static let maxClients = 64
    static let header = "x-hongmix-client"

    private struct Entry { var label: Int; var seen: TimeInterval; var cmd: TimeInterval }
    private var list: [String: Entry] = [:]
    private let lock = NSLock()

    /// The page's token, if it is a plausible one (8–64 letters, digits, - or _).
    static func token(_ headers: [String: String]) -> String? {
        guard let t = headers[header], (8...64).contains(t.count),
              t.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }) else { return nil }
        return t
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// A request from this page (`command`: an /api function).
    func touch(_ token: String, command: Bool = false) {
        let now = Self.now
        lock.lock(); defer { lock.unlock() }
        if var e = list[token] {
            e.seen = now
            if command { e.cmd = now }
            list[token] = e
            return
        }
        list = list.filter { now - $0.value.seen < 30 }       // gone for 30 s: forget (its number is free again)
        if list.count >= Self.maxClients, let old = list.min(by: { $0.value.seen < $1.value.seen }) { list[old.key] = nil }
        let used = Set(list.values.map(\.label))
        var n = 1
        while used.contains(n) { n += 1 }
        list[token] = Entry(label: n, seen: now, cmd: command ? now : 0)
    }

    /// JSON for `/remote/ping`: this device's number, other devices seen in the last 6 s, and the number of
    /// another device that sent a command in the last 3 s (0 = none). `hold`: the long-press option.
    func status(_ token: String?) -> String {
        let now = Self.now
        lock.lock()
        let me = token.flatMap { list[$0] }
        let others = list.filter { $0.key != token && now - $0.value.seen < 6 }
        let last = others.values.filter { $0.cmd > 0 && now - $0.cmd < 3 }.max(by: { $0.cmd < $1.cmd })
        lock.unlock()
        return WebRemote.json(["me": me?.label ?? 0, "others": others.count, "cmd": last?.label ?? 0,
                               "hold": WebRemote.holdDanger] as [String: Any])
    }

    /// Devices seen in the last 6 s (tests / stats).
    var activeCount: Int {
        let now = Self.now
        lock.lock(); defer { lock.unlock() }
        return list.values.filter { now - $0.seen < 6 }.count
    }
}
