import Foundation
import AppKit
import CoreVideo
import QuartzCore

/// Teleprompter: the script and the ONE playback state on this Mac (PrompterLogic.swift). Every view follows it:
/// the native inputs (PrompterInput, any number, each with a display profile), the operator preview in the
/// Teleprompter window and browsers (PrompterRemote). Main thread; render queues read `snapshot()`.
final class PrompterEngine: ObservableObject {
    static let shared = PrompterEngine()

    @Published private(set) var doc = PrompterDoc()
    @Published private(set) var playback = PrompterPlayback(script: PrompterScript())
    /// Goes up with every applied script change (browsers fetch the text again).
    @Published private(set) var version = 1
    /// A browser holds the control (paired with the PIN).
    @Published private(set) var remoteControl = false
    @Published private(set) var pin: String
    private var pairing = PrompterPairing()

    /// The profile the operator preview shows (exactly as that output, WYSIWYG), and whether mirrored too.
    /// Per session, not saved. Read by the preview on the main thread.
    @Published var previewProfile: UUID?
    @Published var previewMirrored = false

    /// Characters on a line of the operator preview: "one line back" from a browser uses it.
    var lineChars: Double = 40

    struct Snapshot {
        var script: PrompterScript
        var playback: PrompterPlayback
        var profiles: [PrompterProfile]
        var version: Int
        var looks: Int          // goes up with every profile change
    }
    private let lock = NSLock()
    private var snap: Snapshot
    private var looks = 0

    private init() {
        pin = pairing.pin
        snap = Snapshot(script: PrompterScript(), playback: PrompterPlayback(script: PrompterScript()), profiles: PrompterProfile.standard, version: 1, looks: 0)
        publish()
    }

    func snapshot() -> Snapshot { lock.lock(); defer { lock.unlock() }; return snap }
    private func publish() {
        let s = Snapshot(script: doc.script, playback: playback, profiles: doc.profiles, version: version, looks: looks)
        lock.lock(); snap = s; lock.unlock()
    }
    var now: Double { CACurrentMediaTime() }
    var script: PrompterScript { doc.script }
    func pos() -> PrompterPos { playback.pos(doc.script, at: now) }

    // MARK: Transport (operator, browser)

    private func change(_ f: (inout PrompterPlayback, PrompterScript, Double) -> Void) {
        f(&playback, doc.script, now)
        doc.wpm = playback.wpm
        publish()
    }
    func toggle() { change { $0.toggle($1, at: $2) } }
    func play() { change { p, _, t in p.play(at: t) } }
    func pause() { change { $0.pause($1, at: $2) } }
    func faster() { change { $0.setWPM($0.wpm + 10, $1, at: $2) } }
    func slower() { change { $0.setWPM($0.wpm - 10, $1, at: $2) } }
    func setWPM(_ w: Double) { change { $0.setWPM(w, $1, at: $2) } }
    func lineBack() { let n = lineChars; change { $0.back(chars: n, $1, at: $2) } }
    func lineForward() { let n = lineChars; change { $0.scroll(by: n, $1, at: $2) } }
    func scroll(chars: Double) { change { $0.scroll(by: chars, $1, at: $2) } }
    func move(to p: PrompterPos) {
        change { pb, s, t in pb.scroll(by: s.global(p) - s.global(pb.pos(s, at: t)), s, at: t) }
    }
    func nextBlock() { change { $0.nextBlock($1, at: $2) } }
    func previousBlock() { change { $0.previousBlock($1, at: $2) } }
    func jump(to id: UUID) { change { $0.jump(to: id, $1, at: $2) } }
    func setBlack(_ on: Bool) { change { $0.setBlack(on, $1, at: $2) } }
    func toggleBlack() { setBlack(!playback.black) }

    // MARK: Script and profiles

    /// An edit the operator applies: the same words stay on the reading line.
    func apply(_ s: PrompterScript) {
        guard s != doc.script else { return }
        playback.apply(from: doc.script, to: s, at: now)
        doc.script = s
        version += 1
        publish()
    }

    func update(_ p: PrompterProfile) {
        guard let i = doc.profiles.firstIndex(where: { $0.id == p.id }), doc.profiles[i] != p else { return }
        doc.profiles[i] = p
        looks += 1
        publish()
    }
    func addProfile() -> PrompterProfile {
        let p = PrompterProfile(name: L("프로필") + " \(doc.profiles.count + 1)")
        doc.profiles.append(p); looks += 1; publish()
        return p
    }
    func removeProfile(_ id: UUID) {
        guard doc.profiles.count > 1 else { return }
        doc.profiles.removeAll { $0.id == id }; looks += 1; publish()
    }
    func profile(_ id: UUID?) -> PrompterProfile { doc.profiles.first { $0.id == id } ?? doc.profiles[0] }

    /// Opening a production (nil = none in the file): paused at the start of its script.
    func load(_ d: PrompterDoc?) {
        doc = d ?? PrompterDoc()
        playback = PrompterPlayback(script: doc.script)
        playback.wpm = doc.wpm
        version += 1; looks += 1
        publish()
    }

    // MARK: Browser control

    /// The operator takes the control back: the browser's session ends, the PIN changes.
    func takeOver() { pairing.takeOver(); pin = pairing.pin; remoteControl = false }
    fileprivate func pair(_ tried: String) -> String? {
        let s = pairing.pair(pin: tried, now: now)
        if s != nil { remoteControl = true }
        if pin != pairing.pin { pin = pairing.pin }         // five wrong tries: a new PIN
        return s
    }
    fileprivate func allows(_ s: String?) -> Bool { pairing.allows(s) }
}

/// Input "Teleprompter": the script drawn natively with one display profile (mirrored glass, straight control
/// view …), so it routes like any source (monitor, display, HDMI/DeckLink, MultiView) without the network.
/// Draws on its own queue at 60 Hz, only when the picture changes.
final class PrompterInput: InputSource {
    private let queue = DispatchQueue(label: "hongmix.prompter", qos: .userInitiated)
    private var tick: DispatchSourceTimer?
    private var pool: CVPixelBufferPool?
    private var layout: PrompterLayout?
    private var layoutKey = ""
    private var lastKey = ""
    private static let size = (w: 1920, h: 1080)
    /// replaceInput makes a new input when the profile changes, so a copy is enough (read on the draw queue)
    private let profileID: UUID?

    override init(config: InputConfig) {
        profileID = config.prompterProfile
        super.init(config: config)
        video.followsProgramRate = true
    }

    override func start() {
        pool = PixelBufferFactory.makePool(width: Self.size.w, height: Self.size.h, minimumCount: 3)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.draw() }
        t.resume()
        tick = t
        postStatus(Int32(MC_STATE_RUNNING), L("텔레프롬프터"))
    }

    override func stop() {
        tick?.cancel()
        tick = nil
    }

    private func draw() {
        let s = PrompterEngine.shared.snapshot()
        let profile = s.profiles.first { $0.id == profileID } ?? s.profiles[0]
        let W = CGFloat(Self.size.w), H = CGFloat(Self.size.h)
        let lk = "\(s.version)|\(s.looks)|\(profile.id)"
        if lk != layoutKey { layout = PrompterPainter.layout(s.script, profile, W: W, H: H, names: false); layoutKey = lk }
        let pos = s.playback.pos(s.script, at: CACurrentMediaTime())
        let y = layout.map { $0.y(pos) } ?? 0
        let key = "\(lk)|\(Int((y * 4).rounded()))|\(s.playback.black)"
        if key == lastKey { return }
        lastKey = key
        guard let pool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let ctx = CGContext(data: base, width: Self.size.w, height: Self.size.h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        PrompterPainter.paint(ctx, W: W, H: H, profile: profile, layout: layout, at: pos, black: s.playback.black,
                              labels: (L("왼쪽"), L("오른쪽")))
        video.store(pb)
    }
}

/// Browser views of the teleprompter on the HongMix web server, off unless switched on (Teleprompter window):
///   /prompter/view/<profile>?key=  read-only reading page (its own key; the text is laid out by the browser)
///   /prompter/control              control page; pairs with the 6-digit PIN shown in HongMix
///   /prompter/state?key=|s=&v=     state (script only when the version differs), polled
///   /prompter/pair?pin=  /prompter/cmd?s=&a=   pairing and commands (the paired session only)
/// Views follow a place in the text (block + character), never pixels.
enum PrompterRemote {
    static let enabledKey = "prompterNetwork"
    static let tokenKey = "prompterViewToken"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var token: String {
        if let t = UserDefaults.standard.string(forKey: tokenKey), !t.isEmpty { return t }
        return newToken()
    }
    @discardableResult static func newToken() -> String {
        let t = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(t, forKey: tokenKey)
        return t
    }

    static func isPath(_ p: String) -> Bool { p == "/prompter" || p.hasPrefix("/prompter/") }

    static func link(_ path: String) -> String {
        let host = APIAccess.mode == "local" ? "localhost" : (HTTPAPIServer.localIPAddress() ?? "localhost")
        return "http://\(host):8088\(path)"
    }
    static func viewLink(_ p: PrompterProfile) -> String { link("/prompter/view/\(p.id.uuidString.lowercased())?key=\(token)") }
    static var controlLink: String { link("/prompter/control") }

    private static let json = "application/json; charset=utf-8", htmlType = "text/html; charset=utf-8", text = "text/plain; charset=utf-8"

    static func route(_ path: String, _ q: [String: String]) -> (String, String, String)? {
        guard isPath(path) else { return nil }
        guard Thread.isMainThread else { return DispatchQueue.main.sync { route(path, q) } }
        guard enabled else { return ("404 Not Found", text, "teleprompter network access is off (HongMix › Teleprompter)") }
        let e = PrompterEngine.shared
        let viewer = TalentAccess.keyMatches(q["key"], token: token)
        let controller = e.allows(q["s"])
        switch path {
        case "/prompter/control", "/prompter/control/":
            return ("200 OK", htmlType, page(control: true, profile: nil))
        case "/prompter/pair":
            guard let s = e.pair(q["pin"] ?? "") else { return ("403 Forbidden", text, "wrong PIN (5 tries a minute)") }
            return ("200 OK", json, "{\"s\":\"\(s)\"}")
        case "/prompter/state":
            guard viewer || controller else { return ("403 Forbidden", text, q["s"] != nil ? "control taken over" : "invalid or expired link") }
            return ("200 OK", json, state(e, since: Int(q["v"] ?? "") ?? -1, profile: q["pr"]))
        case "/prompter/cmd":
            guard controller else { return ("403 Forbidden", text, "control taken over") }      // a view key never controls
            if let err = perform(e, q) { return ("400 Bad Request", text, err) }
            return ("200 OK", json, state(e, since: Int(q["v"] ?? "") ?? -1, profile: nil))
        default:
            if path.hasPrefix("/prompter/view/") {
                guard viewer else { return ("403 Forbidden", text, "invalid or expired link") }
                let id = String(path.dropFirst("/prompter/view/".count))
                guard let p = e.doc.profiles.first(where: { $0.id.uuidString.lowercased() == id || $0.name.lowercased() == id }) else {
                    return ("404 Not Found", text, "no such profile")
                }
                return ("200 OK", htmlType, page(control: false, profile: p))
            }
            return ("404 Not Found", text, "not found")
        }
    }

    private static func perform(_ e: PrompterEngine, _ q: [String: String]) -> String? {
        switch q["a"] ?? "" {
        case "toggle": e.toggle()
        case "play": e.play()
        case "pause": e.pause()
        case "faster": e.faster()
        case "slower": e.slower()
        case "line": e.lineBack()
        case "linefwd": e.lineForward()
        case "next": e.nextBlock()
        case "prev": e.previousBlock()
        case "black": e.setBlack(q["on"] == "1")
        case "scroll":
            guard let c = Double(q["c"] ?? ""), c.isFinite else { return "c = characters" }
            e.scroll(chars: max(-5000, min(5000, c)))
        case "jump":
            guard let id = UUID(uuidString: q["b"] ?? "") else { return "b = block id" }
            e.jump(to: id)
        default: return "unknown action"
        }
        return nil
    }

    /// The state as JSON: playback (PrompterWire), the script when the browser's version is older, the profile.
    private static func state(_ e: PrompterEngine, since v: Int, profile: String?) -> String {
        var d: [String: Any] = [:]
        let w = e.playback.wire(e.script, version: e.version, now: e.now)
        d["w"] = ["v": w.v, "b": w.b, "c": w.c, "cps": w.cps, "p": w.p, "k": w.k, "wpm": w.wpm]
        d["remote"] = e.remoteControl
        if v != e.version {
            d["script"] = e.script.blocks.map { ["id": $0.id.uuidString, "name": $0.name, "text": $0.text] }
        }
        if let profile, let p = e.doc.profiles.first(where: { $0.id.uuidString.lowercased() == profile.lowercased() }),
           let data = try? JSONEncoder().encode(p), let o = try? JSONSerialization.jsonObject(with: data) {
            d["profile"] = o
        }
        let data = (try? JSONSerialization.data(withJSONObject: d)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func page(control: Bool, profile: PrompterProfile?) -> String {
        let WL = WebRemote.WL
        return WebRemote.fill(html, [
            "lost": WL("연결 끊김"), "pin": WL("HongMix 텔레프롬프터 창에 있는 PIN을 입력하세요"), "pair": WL("제어 연결"),
            "wrong": WL("PIN이 틀렸습니다"), "taken": WL("HongMix에서 제어를 가져갔습니다. 다시 연결하려면 새 PIN을 입력하세요."),
            "play": WL("시작"), "pause": WL("일시정지"), "black": WL("블랙"), "line": WL("한 줄 뒤로"),
            "prev": WL("이전 블록"), "next": WL("다음 블록"), "slower": WL("느리게"), "faster": WL("빠르게"),
            "left": WL("왼쪽"), "right": WL("오른쪽"),
        ]).replacingOccurrences(of: "__MODE__", with: control ? "control" : "view")
          .replacingOccurrences(of: "__PROFILE__", with: profile?.id.uuidString ?? "")
    }

    // One page for both: the view shows only the text (with the profile's look); the control page adds the
    // blocks, the transport and the reading line. Text is laid out by the browser; the synced place
    // (block + character) is put on the reading line, moving on by itself at `cps` between polls.
    private static let html = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="mobile-web-app-capable" content="yes"><title>Teleprompter</title>
<style>
*{box-sizing:border-box}html,body{margin:0;height:100%;overflow:hidden;background:#000;color:#fff;font-family:-apple-system,system-ui,sans-serif}
#stage{position:fixed;inset:0;overflow:hidden}#rot{position:absolute;inset:0}
#clip{position:absolute;left:0;right:0;overflow:hidden}
#txt{position:absolute;left:0;right:0;margin:auto;will-change:transform;font-weight:700;white-space:pre-wrap;overflow-wrap:break-word}
.blk{display:block}.nm{display:block;font-size:.45em;opacity:.5;letter-spacing:.06em;text-transform:uppercase}
#line{position:absolute;left:0;right:0;height:3px;display:none}.mk{position:absolute;width:0;height:0;border:3vh solid transparent;display:none}
#lost{position:fixed;top:8px;right:10px;font-size:13px;color:#ff6b6b;display:none;z-index:9;background:#000a;padding:3px 8px;border-radius:6px}
#blackv{position:absolute;inset:0;background:#000;display:none}
#tp{position:absolute;inset:8px;border:4px solid;display:none;font-size:12vh;font-weight:700}
#tp span{position:absolute;top:50%;transform:translateY(-50%)}
body.control #stage{right:280px}
#side{display:none;position:fixed;top:0;right:0;bottom:0;width:280px;background:#151517;padding:10px;overflow:auto;font-size:14px}
body.control #side{display:block}
#side button{font:inherit;border:0;border-radius:8px;padding:10px;background:#2c2c31;color:#fff;cursor:pointer;margin:3px 0}
#side button.on{background:#d12b2b}#side button.go{background:#2f6fe0}.row{display:flex;gap:6px}.row button{flex:1}
.b{display:block;width:100%;text-align:left}.b.cur{outline:2px solid #2f6fe0}
#pairbox{position:fixed;inset:0;background:#151517;display:none;align-items:center;justify-content:center;flex-direction:column;gap:12px;z-index:10;padding:20px;text-align:center}
#pairbox input{font:28px ui-monospace,monospace;width:200px;text-align:center;padding:10px;border-radius:8px;border:1px solid #444;background:#222;color:#fff;letter-spacing:.2em}
#pairbox button{font:inherit;padding:10px 24px;border:0;border-radius:8px;background:#2f6fe0;color:#fff}
#wpm{color:#aaa;text-align:center;margin:6px 0}
</style></head><body>
<div id="stage"><div id="rot"><div id="clip"><div id="txt"></div></div><div id="line"></div><div class="mk" id="mkl"></div><div class="mk" id="mkr"></div>
<div id="tp"><span id="tpl"></span><span id="tpr"></span></div><div id="blackv"></div></div></div>
<div id="lost"></div>
<div id="side"><div class="row"><button id="play" class="go"></button><button id="blk"></button></div>
<div class="row"><button id="slower"></button><button id="faster"></button></div><div id="wpm"></div>
<div class="row"><button id="prev"></button><button id="next"></button></div><button id="line1" class="b"></button>
<div id="blocks"></div></div>
<div id="pairbox"><div id="pinmsg"></div><input id="pin" inputmode="numeric" maxlength="6" autocomplete="off"><button id="pairb"></button></div>
<script>
const T=__T__,$=id=>document.getElementById(id),Q=new URLSearchParams(location.search),MODE='__MODE__',PR='__PROFILE__';
const lang=document.documentElement.lang,t=k=>T[k][lang=='en'?1:0];
const K=Q.get('key')||'';let S=localStorage.getItem('hmPrompterSession')||'';
if(MODE=='control')document.body.classList.add('control');
// control view: straight, names on, a reading line
let P={mirrorH:false,mirrorV:false,x:0,y:0,scale:1,rotation:0,fontSize:.06,lineSpacing:1.3,width:.85,margin:.03,fg:'#FFFFFF',bg:'#000000',readLine:.33,showLine:true,showMarks:true,testPattern:false};
let blocks=[],ver=-1,W=null,recv=0,lost=false,lines=null,lastLook='';
function texts(){$('lost').textContent=t('lost');$('play').textContent=t('play');$('blk').textContent=t('black');$('slower').textContent=t('slower');
 $('faster').textContent=t('faster');$('prev').textContent=t('prev');$('next').textContent=t('next');$('line1').textContent=t('line');
 $('pinmsg').textContent=t('pin');$('pairb').textContent=t('pair');$('tpl').textContent='← '+t('left');$('tpr').textContent=t('right')+' →'}
function buildText(){const x=$('txt');x.innerHTML='';blocks.forEach((b,i)=>{const d=document.createElement('div');d.className='blk';
 if(i>0)d.style.marginTop='0.6em';if(MODE=='control'){const n=document.createElement('span');n.className='nm';n.textContent=b.name;d.appendChild(n)}
 const s=document.createElement('span');s.textContent=b.text;d.appendChild(s);b.node=s.firstChild||s.appendChild(document.createTextNode(''));x.appendChild(d)});
 lines=null;const bl=$('blocks');bl.innerHTML='';blocks.forEach(b=>{const e=document.createElement('button');e.className='b';e.textContent=b.name;e.onclick=()=>cmd('jump',{b:b.id});b.btn=e;bl.appendChild(e)})}
function look(){const st=$('stage'),H=st.clientHeight,Wd=st.clientWidth;document.body.style.background=P.bg;st.style.background=P.bg;
 const x=$('txt');x.style.color=P.fg;x.style.fontSize=(P.fontSize*H)+'px';x.style.lineHeight=P.lineSpacing;x.style.width=(P.width*100)+'%';
 const m=P.margin*H;$('clip').style.top=m+'px';$('clip').style.bottom=m+'px';
 $('rot').style.transform=`translate(${P.x*100}%,${P.y*100}%) rotate(${P.rotation}deg) scale(${P.scale*(P.mirrorH?-1:1)},${P.scale*(P.mirrorV?-1:1)})`;
 const ry=P.readLine*H;$('line').style.top=(ry-1.5)+'px';$('line').style.background=P.fg;$('line').style.opacity=.3;$('line').style.display=P.showLine?'block':'none';
 const my=ry+P.fontSize*H*.5;[['mkl','left','borderLeftColor'],['mkr','right','borderRightColor']].forEach(([id,side,bc])=>{const k=$(id);k.style.display=P.showMarks?'block':'none';
  k.style.top=`calc(${my}px - 3vh)`;k.style[side]='0';k.style.borderLeftColor=k.style.borderRightColor='transparent';k.style[bc]=P.fg;k.style.opacity=.55});
 $('tp').style.display=P.testPattern?'block':'none';$('tp').style.color=P.fg;$('tp').style.borderColor=P.fg;$('tpl').style.left='5%';$('tpr').style.right='5%';
 $('clip').style.display=P.testPattern?'none':'block';lines=null}
// per block: the starts of its lines (found once per layout, binary search on the text's rectangles)
function topOf(node,i){const r=document.createRange();r.setStart(node,i);r.setEnd(node,Math.min(i+1,node.length));const q=r.getClientRects();return q.length?q[0].top:null}
function measure(){const rot=$('rot'),tf=rot.style.transform;rot.style.transform='';const base=$('txt').getBoundingClientRect().top;blocks.forEach(b=>{const n=b.node,L=n.length,starts=[0],ys=[];
 if(!L){const r=b.node.parentNode.getBoundingClientRect();b.ys=[r.top-base];b.starts=[0];b.lh=r.height||1;return}
 let s=0;while(s<L){const y=topOf(n,s);ys.push(y-base);let lo=s,hi=L-1;while(lo<hi){const m=(lo+hi+1)>>1;if(topOf(n,m)<=y+1)lo=m;else hi=m-1}s=lo+1;if(s<L)starts.push(s)}
 b.starts=starts;b.ys=ys;b.lh=parseFloat(getComputedStyle($('txt')).fontSize)*P.lineSpacing});rot.style.transform=tf;lines=1}
function yOf(bid,c){const b=blocks.find(x=>x.id==bid)||blocks[0];if(!b)return 0;if(!lines)measure();
 let k=0;while(k+1<b.starts.length&&b.starts[k+1]<=c)k++;const s=b.starts[k],e=k+1<b.starts.length?b.starts[k+1]:b.node.length;
 return b.ys[k]+(e>s?Math.min(1,(c-s)/(e-s)):0)*b.lh}
// the place now: the last state, moved on while playing (frozen when the connection is lost)
function place(){if(!W)return null;let c=W.c,bi=blocks.findIndex(b=>b.id==W.b);if(bi<0)return null;
 if(W.p&&!lost)c+=W.cps*(performance.now()-recv)/1000;
 while(bi<blocks.length-1&&c>=blocks[bi].node.length){c-=blocks[bi].node.length;bi++}c=Math.min(c,blocks[bi].node.length)
 return[blocks[bi].id,c]}
let shown=null;function frame(){const p=place();if(p){const H=$('stage').clientHeight,target=P.readLine*H-P.margin*H-yOf(p[0],p[1]);
 shown=(shown==null||Math.abs(target-shown)>H*.5)?target:shown+(target-shown)*.35;$('txt').style.transform=`translateY(${shown}px)`}
 requestAnimationFrame(frame)}
function apply(d){if(d.script){blocks=d.script;buildText();ver=d.w.v}if(d.profile){const k=JSON.stringify(d.profile);if(k!=lastLook){lastLook=k;P=d.profile;look()}}
 W=d.w;recv=performance.now();lost=false;$('lost').style.display='none';
 $('blackv').style.display=(W.k&&MODE!='control')?'block':'none';$('txt').style.opacity=(W.k&&MODE=='control')?.35:1;
 $('play').textContent=W.p?t('pause'):t('play');$('play').className=W.p?'on':'go';$('blk').className=W.k?'on':'';$('wpm').textContent=Math.round(W.wpm)+' wpm';
 blocks.forEach(b=>b.btn&&b.btn.classList.toggle('cur',b.id==W.b))}
function q(extra){const p=new URLSearchParams(Object.assign({v:ver},extra));if(MODE=='control')p.set('s',S);else{p.set('key',K);p.set('pr',PR)}return p}
function needPin(msg){if($('pairbox').style.display=='flex')return;$('pairbox').style.display='flex';if(msg)$('pinmsg').textContent=msg;$('pin').focus()}
function cmd(a,extra){if(MODE!='control')return;fetch('/prompter/cmd?'+q(Object.assign({a:a},extra||{})),{cache:'no-store'}).then(r=>{if(r.status==403){needPin(t('taken'));return null}return r.ok?r.json():null}).then(d=>{if(d)apply(d)}).catch(()=>{})}
let busy=false;function poll(){if(busy)return;busy=true;const c=new AbortController(),tm=setTimeout(()=>c.abort(),2000);
 fetch('/prompter/state?'+q({}),{cache:'no-store',signal:c.signal}).then(r=>{if(r.status==403&&MODE=='control'){needPin(S?t('taken'):'');throw 1}if(!r.ok)throw 0;return r.json()}).then(apply)
 .catch(e=>{if(e!==1){if(W&&W.p&&!lost){W.c+=W.cps*(performance.now()-recv)/1000}lost=true;$('lost').style.display='block'}}).finally(()=>{clearTimeout(tm);busy=false})}
$('pairb').onclick=()=>fetch('/prompter/pair?pin='+encodeURIComponent($('pin').value),{cache:'no-store'}).then(r=>r.ok?r.json():null).then(d=>{
 if(!d){$('pinmsg').textContent=t('wrong');return}S=d.s;localStorage.setItem('hmPrompterSession',S);$('pairbox').style.display='none';$('pin').value='';ver=-1;poll()});
$('pin').onkeydown=e=>{if(e.key=='Enter')$('pairb').click()};
$('play').onclick=()=>cmd(W&&W.p?'pause':'play');$('blk').onclick=()=>cmd('black',{on:W&&W.k?0:1});$('slower').onclick=()=>cmd('slower');$('faster').onclick=()=>cmd('faster');
$('prev').onclick=()=>cmd('prev');$('next').onclick=()=>cmd('next');$('line1').onclick=()=>cmd('line');
// manual scrolling (control page): wheel / touch drag, in characters at the current line's density
function cpl(){const p=place();if(!p||!lines)return 40;const b=blocks.find(x=>x.id==p[0]);return b&&b.starts.length>1?b.node.length/b.starts.length:40}
let acc=0,accT=null;function scrollBy(px){if(MODE!='control')return;const lh=parseFloat(getComputedStyle($('txt')).fontSize)*P.lineSpacing;acc+=px/lh*cpl();
 if(!accT)accT=setTimeout(()=>{const c=Math.round(acc);acc=0;accT=null;if(c)cmd('scroll',{c:c})},80)}
$('stage').addEventListener('wheel',e=>{e.preventDefault();scrollBy(e.deltaY)},{passive:false});
let ty=null;$('stage').addEventListener('touchstart',e=>{ty=e.touches[0].clientY});$('stage').addEventListener('touchmove',e=>{e.preventDefault();const y=e.touches[0].clientY;scrollBy(ty-y);ty=y},{passive:false});
document.addEventListener('keydown',e=>{if(MODE!='control'||e.target.tagName=='INPUT')return;const k={' ':'toggle','ArrowLeft':'slower','ArrowRight':'faster','ArrowUp':'line','ArrowDown':'linefwd','PageUp':'prev','PageDown':'next','b':'black'}[e.key];
 if(!k)return;e.preventDefault();if(k=='toggle')cmd(W&&W.p?'pause':'play');else if(k=='black')cmd('black',{on:W&&W.k?0:1});else cmd(k)});
window.addEventListener('resize',()=>{look()});
document.addEventListener('dblclick',()=>{if(MODE=='view'&&document.documentElement.requestFullscreen)document.documentElement.requestFullscreen().catch(()=>{})});
texts();look();if(MODE=='control'&&!S)needPin('');poll();setInterval(poll,250);requestAnimationFrame(frame);
</script></body></html>
"""#
}
