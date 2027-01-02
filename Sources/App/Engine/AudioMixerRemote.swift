import Foundation

/// Audio Mixer link for a sound engineer: `/mixer?key=TOKEN` (page), `/mixer.json?key=` (levels and meters,
/// polled 5×/s), `/mixer/cmd?key=&a=…` (actions, run as the matching API functions). Like the Talent Cue and
/// Video Cue links, the key replaces the HTTP password for these paths only: the mixer and nothing else.
enum AudioMixerRemote {
    static let tokenKey = "audioMixerRemoteToken"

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
        path == "/mixer" || path == "/mixer/" || path == "/mixer.json" || path == "/mixer/cmd"
    }

    /// Main thread (like the rest of the HTTP routes).
    static func route(_ path: String, _ q: [String: String], _ e: SwitcherEngine) -> (String, String, String)? {
        guard isPath(path) else { return nil }
        guard WebFeature.mixer.isOn else {
            return ("404 Not Found", "text/plain; charset=utf-8", "the Audio Mixer link is off (HongMix › Settings › Web server)")
        }
        guard TalentAccess.keyMatches(q["key"], token: token) else {
            return ("403 Forbidden", "text/plain; charset=utf-8", "invalid or expired link")
        }
        switch path {
        case "/mixer", "/mixer/": return ("200 OK", "text/html; charset=utf-8", page())
        case "/mixer.json": return ("200 OK", "application/json; charset=utf-8", state(e))
        case "/mixer/cmd":
            guard let (fn, args) = command(q) else { return ("400 Bad Request", "text/plain; charset=utf-8", "unknown action") }
            if let err = APIProcessor.perform(fn, args, e) { return ("400 Bad Request", "text/plain; charset=utf-8", err) }
            return ("200 OK", "application/json; charset=utf-8", state(e))
        default: return ("404 Not Found", "text/plain", "not found")
        }
    }

    /// The page's action → an API function and its arguments (only audio functions can be reached).
    static func command(_ q: [String: String]) -> (String, [String: String])? {
        let id = q["id"] ?? "", v = q["v"] ?? ""
        switch q["a"] ?? "" {
        case "vol": return ("SetVolume", ["input": id, "value": v])
        case "mute": return ("Audio", ["input": id])
        case "solo": return ("Solo", ["input": id])
        case "bus": return ("AudioBus", ["input": id, "value": v])
        case "busvol":   // v = "M" or A…G, then value
            // only M or one of the bus letters: b becomes part of a function name below
            guard let b = q["b"], b == "M" || AudioBus.all.dropFirst().contains(b) else { return nil }
            return b == "M" ? ("SetMasterVolume", ["value": v]) : ("SetBus\(b)Volume", ["value": v])
        case "busmute":
            guard let b = q["b"], b == "M" || AudioBus.all.dropFirst().contains(b) else { return nil }
            return b == "M" ? ("MasterAudio", [:]) : ("Bus\(b)Audio", [:])
        default: return nil
        }
    }

    private static func state(_ e: SwitcherEngine) -> String {
        var ins: [[String: Any]] = []
        for i in e.inputs where i.hasAudio || i.kind == .audio {
            let m = e.audioMixer.meter(for: i.id)
            // built step by step: one big literal is too slow for the type checker (Swift 6.2)
            var d: [String: Any] = [:]
            d["id"] = i.id.uuidString
            d["name"] = i.name
            d["vol"] = safeInt(Double(i.volume * 100).rounded())
            d["muted"] = i.muted
            d["solo"] = i.solo
            let letters: [String] = AudioBus.letters(i.buses).map { String($0) }
            d["buses"] = letters
            d["meter"] = Double(max(m.0, m.1))
            d["live"] = e.programID == i.id
            ins.append(d)
        }
        var buses: [[String: Any]] = []
        for b in 0..<AudioMixer.busCount {
            let s = e.busSettings[b], m = e.audioMixer.busMeter(b)
            let letter: String = b == 0 ? "M" : String(AudioBus.all[b])
            var d: [String: Any] = [:]
            d["id"] = letter
            d["name"] = b == 0 ? "Master" : "Bus " + letter
            d["vol"] = safeInt(Double(s.volume * 100).rounded())
            d["muted"] = b == 0 ? e.masterMuted : s.muted
            d["meter"] = Double(max(m.0, m.1))
            buses.append(d)
        }
        return WebRemote.json(["inputs": ins, "buses": buses])
    }

    private static func page() -> String {
        let WL = WebRemote.WL
        return WebRemote.fill(html, ["lost": WL("연결 끊김"), "none": WL("오디오가 있는 입력이 없습니다")])
    }

    private static let html = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>HongMix Audio Mixer</title>
<style>
:root{color-scheme:dark}button{touch-action:manipulation}@media(pointer:coarse){input,textarea,select{font-size:16px}}
*{box-sizing:border-box}body{margin:0;background:#151517;color:#eee;font:13px -apple-system,system-ui,sans-serif;padding:10px}
h1{font-size:16px;margin:2px 0 10px;display:flex;justify-content:space-between}#lost{display:none;color:#ff6b6b}
.row{display:flex;gap:8px;overflow-x:auto;padding-bottom:6px;align-items:stretch}
.st{flex:none;width:86px;background:#1f1f23;border-radius:8px;padding:6px;display:flex;flex-direction:column;align-items:center;gap:5px}
.st.bus{background:#24242a}.st.live{outline:2px solid #d12b2b}
.n{font-weight:700;font-size:11px;width:100%;text-align:center;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fw{display:flex;gap:5px;height:190px;align-items:stretch}
input[type=range]{writing-mode:vertical-lr;direction:rtl;width:26px;height:190px;accent-color:#2f6fe0}
.m{width:8px;background:#000;border-radius:3px;position:relative;overflow:hidden}
.m i{position:absolute;bottom:0;left:0;right:0;background:linear-gradient(to top,#2fbf4f 0%,#2fbf4f 70%,#e0c030 85%,#e04030 100%)}
.v{font-variant-numeric:tabular-nums;color:#aaa}
button{font:inherit;font-weight:700;border:0;border-radius:6px;padding:6px 0;min-height:36px;width:100%;background:#2c2c31;color:#ddd;cursor:pointer}
button.on{background:#d12b2b;color:#fff}button.so.on{background:#c9a227;color:#000}
.bs{display:grid;grid-template-columns:repeat(4,1fr);gap:3px;width:100%}.bs button{padding:3px 0;font-size:12px;min-height:30px}.bs button.on{background:#2f6fe0}
.sep{flex:none;width:2px;background:#333;margin:0 4px}
</style></head><body>
<h1><span>Audio Mixer</span><span id="lost"></span></h1>
<div class="row" id="row"></div>
<script>
const T=__T__,$=id=>document.getElementById(id),K=new URLSearchParams(location.search).get('key')||'';
const lang=document.documentElement.lang,t=k=>T[k][__LANGS__.indexOf(lang)]||T[k][1];
let S=null,sig='',dragging=null;document.addEventListener('pointerup',()=>{dragging=null});document.addEventListener('touchend',()=>{dragging=null});
function cmd(p){return fetch('/mixer/cmd?'+new URLSearchParams(Object.assign({key:K},p)).toString(),{cache:'no-store'}).then(r=>r.ok?r.json():null).then(s=>{if(s)draw(s)}).catch(()=>{})}
const tq={};function cmdT(p){const k=p.a+(p.id||p.b),run=!(k in tq);tq[k]=p;if(run)setTimeout(()=>{const v=tq[k];delete tq[k];cmd(v)},50)}   // one per fader: two fingers
function el(tag,cls,text){const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e}
function strip(x,isBus){const s=el('div','st'+(isBus?' bus':'')+(x.live?' live':''));s.dataset.id=x.id;
 s.appendChild(el('div','n',x.name));const fw=el('div','fw');const r=el('input');r.type='range';r.min=0;r.max=100;r.value=x.vol;
 r.oninput=()=>{dragging=x.id;s.querySelector('.v').textContent=r.value;isBus?cmdT({a:'busvol',b:x.id,v:r.value}):cmdT({a:'vol',id:x.id,v:r.value})};
 r.onchange=()=>{dragging=null};fw.appendChild(r);const m=el('div','m');m.appendChild(el('i'));fw.appendChild(m);s.appendChild(fw);
 s.appendChild(el('div','v',x.vol));
 const mu=el('button',x.muted?'on':'','M');mu.onclick=()=>isBus?cmd({a:'busmute',b:x.id}):cmd({a:'mute',id:x.id});s.appendChild(mu);
 if(!isBus){const so=el('button','so'+(x.solo?' on':''),'S');so.onclick=()=>cmd({a:'solo',id:x.id});s.appendChild(so);
  const bs=el('div','bs');['M','A','B','C','D','E','F','G'].forEach(b=>{const k=el('button',x.buses.includes(b)?'on':'',b);k.onclick=()=>cmd({a:'bus',id:x.id,v:b});bs.appendChild(k)});s.appendChild(bs)}
 return s}
function draw(s){S=s;$('lost').style.display='none';
 const s2=JSON.stringify([s.inputs.map(i=>[i.id,i.name,i.muted,i.solo,i.buses,i.live]),s.buses.map(b=>[b.id,b.muted])]);
 if(s2!=sig&&!dragging){sig=s2;const row=$('row');row.innerHTML='';
  if(!s.inputs.length)row.appendChild(el('div','',t('none')));
  s.inputs.forEach(i=>row.appendChild(strip(i,false)));row.appendChild(el('div','sep'));s.buses.forEach(b=>row.appendChild(strip(b,true)))}
 [...s.inputs.map(i=>[i,false]),...s.buses.map(b=>[b,true])].forEach(([x,isBus])=>{const st=document.querySelector('.st[data-id="'+x.id+'"]');if(!st)return;
  const db=x.meter>0?20*Math.log10(x.meter):-60;st.querySelector('.m i').style.height=Math.max(0,Math.min(100,(db+60)/60*100))+'%';
  if(dragging!=x.id){st.querySelector('input').value=x.vol;st.querySelector('.v').textContent=x.vol}})}
let busy=false;function poll(){if(busy)return;busy=true;const c=new AbortController(),tm=setTimeout(()=>c.abort(),2000);
 fetch('/mixer.json?key='+encodeURIComponent(K),{cache:'no-store',signal:c.signal}).then(r=>{if(!r.ok)throw 0;return r.json()}).then(draw)
 .catch(()=>{$('lost').style.display='inline'}).finally(()=>{clearTimeout(tm);busy=false})}
$('lost').textContent=t('lost');poll();setInterval(poll,200);
</script><!--__WAKE__--></body></html>
"""#
}
