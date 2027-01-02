import Foundation
import QuickLookThumbnailing
import AppKit

/// Remote for Video Cue: `/videocue?key=TOKEN` (page), `/videocue.json?key=` (state, polled),
/// `/videocue/cmd?key=&a=go|stop|panic|next|previous|select&i=` (actions). Like the Talent Cue moderator link:
/// the key replaces the HTTP password for these paths only, so the remote gets Video Cue and nothing else.
enum VideoCueRemote {
    static let tokenKey = "videoCueRemoteToken"

    static var token: String {
        if let t = UserDefaults.standard.string(forKey: tokenKey), !t.isEmpty { return t }
        return newToken()
    }

    @discardableResult static func newToken() -> String {
        let t = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(t, forKey: tokenKey)
        return t
    }

    static func isPath(_ path: String) -> Bool {
        path == "/videocue" || path == "/videocue/" || path == "/videocue.json" || path == "/videocue/cmd"
            || path == "/videocue/thumb"
    }

    static func route(_ path: String, _ q: [String: String]) -> (String, String, String)? {
        guard isPath(path) else { return nil }
        guard WebFeature.videoCue.isOn else {
            return ("404 Not Found", "text/plain; charset=utf-8", "the Video Cue link is off (HongMix › Settings › Web server)")
        }
        guard TalentAccess.keyMatches(q["key"], token: token) else {
            return ("403 Forbidden", "text/plain; charset=utf-8", "invalid or expired link")
        }
        if path != "/videocue" && path != "/videocue/" && player(q) == nil {
            return ("404 Not Found", "text/plain; charset=utf-8", "no such Video Cue player")
        }
        switch path {
        case "/videocue", "/videocue/": return ("200 OK", "text/html; charset=utf-8", page())
        case "/videocue.json": return ("200 OK", "application/json; charset=utf-8", state(q))
        case "/videocue/thumb": return nil      // binary: see thumb(_:)
        case "/videocue/cmd":
            let fn: String
            switch q["a"] ?? "" {
            case "go": fn = "videocuego"
            case "stop": fn = "videocuestop"
            case "panic": fn = "videocuepanic"
            case "next": fn = "videocuenext"
            case "previous": fn = "videocueprevious"
            case "select": fn = "videocueselect"
            default: return ("400 Bad Request", "text/plain; charset=utf-8", "unknown action")
            }
            if let err = player(q)!.api(fn, q["i"] ?? "") { return ("400 Bad Request", "text/plain; charset=utf-8", err) }
            return ("200 OK", "application/json; charset=utf-8", state(q))
        default: return ("404 Not Found", "text/plain", "not found")
        }
    }

    /// `/videocue/thumb?key=&i=` (1-based): the cue's Quick Look thumbnail as JPEG (cached per file).
    static func thumb(_ q: [String: String]) -> Data? {
        guard WebFeature.videoCue.isOn, TalentAccess.keyMatches(q["key"], token: token), let i = apiInt(q["i"] ?? "") else { return nil }
        let path: String? = DispatchQueue.main.sync {
            guard let cues = player(q)?.list.cues else { return nil }
            return cues.indices.contains(i - 1) ? cues[i - 1].path : nil
        }
        guard let path else { return nil }
        thumbLock.lock(); let hit = thumbs[path]; thumbLock.unlock()
        if let hit { return hit }
        let req = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 160, height: 90),
                                               scale: 2, representationTypes: .thumbnail)
        let done = DispatchSemaphore(value: 0)
        var jpg: Data?
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
            if let cg = rep?.cgImage {
                jpg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        if let jpg { thumbLock.lock(); thumbs[path] = jpg; thumbLock.unlock() }
        return jpg
    }
    private static var thumbs: [String: Data] = [:]
    private static let thumbLock = NSLock()

    /// `p=` (1-based) picks the cue player; no `p` = player 1. A `p` that doesn't exist here is nil: a phone
    /// with a player 2 link must never drive player 1 (and a link must not make new players).
    private static func player(_ q: [String: String]) -> VideoCueEngine? {
        guard let p = q["p"], !p.isEmpty else { return .shared }
        return VideoCueEngine.players.first { $0.number == apiInt(p) }
    }

    private static func state(_ q: [String: String]) -> String {
        guard Thread.isMainThread else { return DispatchQueue.main.sync { state(q) } }
        guard let v = player(q) else { return "{}" }
        let liveCue = v.liveIndex
        let s: [String: Any] = [
            "cues": v.list.cues.map { ["name": $0.displayName, "kind": $0.kind.rawValue] },
            "selected": v.selected,
            "live": liveCue ?? -1,
            "remaining": v.remaining.map { Int($0.rounded(.up)) } ?? -1,
        ]
        return WebRemote.json(s)
    }

    private static func page() -> String {
        let WL = WebRemote.WL
        return WebRemote.fill(html, [
            "lost": WL("연결 끊김"), "next": WL("다음"), "prev": WL("이전"), "panicAsk": WL("모두 즉시 끌까요?"),
            "upNext": WL("다음 큐"), "playing": WL("재생 중"), "nothing": WL("재생 중인 큐 없음"),
        ])
    }

    private static let html = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>Video Cue</title>
<style>
:root{color-scheme:dark}button{touch-action:manipulation}@media(pointer:coarse){input,textarea,select{font-size:16px}}
*{box-sizing:border-box}body{margin:0;background:#151517;color:#eee;font:15px -apple-system,system-ui,sans-serif;padding:12px;max-width:900px;margin:auto}
h1{font-size:17px;margin:4px 0 10px;display:flex;justify-content:space-between}
#lost{display:none;color:#ff6b6b}
.now{background:#1f1f23;border-radius:10px;padding:12px;margin-bottom:10px}
.now small{color:#999;text-transform:uppercase;letter-spacing:.06em;font-size:11px}
.now div{font-size:20px;font-weight:700;margin-top:2px}.now .rem{font-variant-numeric:tabular-nums;color:#ff8a80}
.keys{display:grid;grid-template-columns:1fr 1fr 1fr;gap:8px;margin:10px 0}
button{font:inherit;font-weight:700;border:0;border-radius:10px;padding:16px 10px;background:#2c2c31;color:#fff;cursor:pointer}
#go{background:#1f9d4c;font-size:22px;grid-column:span 3;padding:22px}#stop{background:#b8860b}#panic{background:#d12b2b}
.cue{display:flex;gap:10px;align-items:center;background:#1f1f23;border-radius:8px;padding:10px;margin:6px 0;cursor:pointer}
.cue .th{width:80px;height:45px;object-fit:cover;border-radius:4px;background:#000;flex:none}
.now div,.cue span:last-child{min-width:0;overflow-wrap:anywhere}.cue.sel{outline:2px solid #2f6fe0}.cue.live{background:#4a1515}.cue .n{color:#888;width:24px;text-align:right}
</style></head><body>
<h1><span>Video Cue</span><span id="lost"></span></h1>
<div class="now"><small id="lp"></small><div id="pl"></div><div class="rem" id="rm"></div></div>
<div class="now"><small id="ln"></small><div id="nx"></div></div>
<div class="keys"><button id="go">GO</button><button id="prev"></button><button id="stop">STOP</button><button id="nextb"></button>
<button id="panic" style="grid-column:span 3">PANIC</button></div>
<div id="list"></div>
<script>
const T=__T__,$=id=>document.getElementById(id),K=new URLSearchParams(location.search).get('key')||'',P=new URLSearchParams(location.search).get('p')||'1';
const lang=document.documentElement.lang,t=k=>T[k][__LANGS__.indexOf(lang)]||T[k][1];
let S=null,sig='';
function cmd(a,extra){const p=new URLSearchParams(Object.assign({key:K,p:P,a:a},extra||{}));
 return fetch('/videocue/cmd?'+p.toString(),{cache:'no-store'}).then(r=>r.ok?r.json():null).then(s=>{if(s)draw(s)}).catch(()=>{})}
function fmt(s){return s<0?'':Math.floor(s/60)+':'+String(s%60).padStart(2,'0')}
function draw(s){S=s;$('lost').style.display='none';
 $('pl').textContent=s.live>=0?s.cues[s.live].name:t('nothing');$('rm').textContent=s.live>=0?fmt(s.remaining):'';
 $('nx').textContent=s.selected<s.cues.length?s.cues[s.selected].name:'—';
 const s2=JSON.stringify([s.cues,s.selected,s.live]);if(s2==sig)return;sig=s2;
 const l=$('list');l.innerHTML='';
 s.cues.forEach((c,i)=>{const r=document.createElement('div');r.className='cue'+(i==s.selected?' sel':'')+(i==s.live?' live':'');
  const n=document.createElement('span');n.className='n';n.textContent=i+1;r.appendChild(n);
  const im=document.createElement('img');im.className='th';im.src='/videocue/thumb?key='+encodeURIComponent(K)+'&p='+P+'&i='+(i+1)+'&n='+encodeURIComponent(c.name);
  im.onerror=()=>{im.style.visibility='hidden'};r.appendChild(im);
  const x=document.createElement('span');x.textContent=c.name;r.appendChild(x);
  r.onclick=()=>cmd('select',{i:i+1});l.appendChild(r)})}
$('lost').textContent=t('lost');$('lp').textContent=t('playing');$('ln').textContent=t('upNext');
$('prev').textContent='◀ '+t('prev');$('nextb').textContent=t('next')+' ▶';
$('go').onclick=()=>cmd('go');$('stop').onclick=()=>cmd('stop');$('prev').onclick=()=>cmd('previous');$('nextb').onclick=()=>cmd('next');
$('panic').onclick=()=>{if(confirm(t('panicAsk')))cmd('panic')};
let busy=false;function poll(){if(busy)return;busy=true;const c=new AbortController(),tm=setTimeout(()=>c.abort(),2000);
 fetch('/videocue.json?key='+encodeURIComponent(K)+'&p='+P,{cache:'no-store',signal:c.signal}).then(r=>{if(!r.ok)throw 0;return r.json()}).then(draw)
 .catch(()=>{$('lost').style.display='inline'}).finally(()=>{clearTimeout(tm);busy=false})}
poll();setInterval(poll,500);
</script><!--__WAKE__--></body></html>
"""#
}
