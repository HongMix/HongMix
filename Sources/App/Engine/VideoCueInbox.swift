import Foundation
import Network
import QuartzCore

/// Video Cue inbox for editors: `/videocue/inbox?key=TOKEN[&p=player]` is a page where an editor drops media
/// files (laptop or phone); `/videocue/upload?key=&p=&name=&file=` takes one file as the request body.
/// Each file lands in ~/Movies/HongMix/Inbox/<editor>/ and at the end of the playlist "Inbox – <editor>" of
/// that player. Nothing ever goes on air by itself. Its own key: an editor can add files, not run the show.
enum VideoCueInbox {
    static let tokenKey = "videoCueInboxToken"
    /// Off by default: with it off the inbox link answers 404 and no file can be sent to this Mac.
    static let enabledKey = "videoCueInboxEnabled"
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

    static func isPath(_ path: String) -> Bool { path == "/videocue/inbox" || path == "/videocue/upload" }

    static var folder: String { ("~/Movies/HongMix/Inbox" as NSString).expandingTildeInPath }
    /// Space kept free on the disk: an upload never fills it up (recordings run from the same disk).
    static let reserve = 5_000_000_000

    /// true while a stream / recording / other output runs (set by SwitcherEngine; main thread).
    static var outputsLive: () -> Bool = { false }
    /// Its last value, for the HTTP queue (refreshed about once a second while an upload runs).
    private static var live = false
    private static let liveLock = NSLock()
    private static func refreshLive() {
        DispatchQueue.main.async { let v = outputsLive(); liveLock.lock(); live = v; liveLock.unlock() }
    }
    /// Bytes promised to uploads still running: several at once must not eat the free-space floor together.
    private static var reserved: Int64 = 0
    private static func claim(_ n: Int64, free: Int64) -> Bool {
        liveLock.lock(); defer { liveLock.unlock() }
        guard CueInbox.fits(size: Int(n), free: free, reserved: reserved, floor: Int64(Self.reserve)) else { return false }
        reserved += n; active += 1; return true
    }
    private static func release(_ n: Int64) { liveLock.lock(); reserved -= n; active -= 1; liveLock.unlock() }
    /// Uploads running now (claimed, not yet released): the speed limit is the total for all of them.
    private static var active = 0
    /// Bytes per second for one upload: the limit split between the uploads running now.
    private static var share: Double {
        liveLock.lock(); defer { liveLock.unlock() }
        return CueInbox.limit(live: live) / Double(max(1, active))
    }
    /// An upload with nothing arriving for this long is dropped (a sender that stalls without closing).
    static let idleTimeout: Double = 30
    /// 2.9.5: the shared helper (exFAT / FAT report 0 for "important usage": it falls back to plain free space,
    /// so an inbox on an exFAT disk no longer refuses every upload as "disk full")
    private static func freeSpace(_ dir: String) -> Int64 { DiskSpace.freeBytes(at: dir) ?? 0 }

    /// The page (GET /videocue/inbox).
    static func route(_ path: String, _ q: [String: String]) -> (String, String, String)? {
        guard path == "/videocue/inbox" else { return nil }
        guard enabled else { return ("404 Not Found", "text/plain; charset=utf-8", "the Video Cue inbox is off") }
        guard TalentAccess.keyMatches(q["key"], token: token) else { return ("403 Forbidden", "text/plain; charset=utf-8", "invalid or expired link") }
        return ("200 OK", "text/html; charset=utf-8", page())
    }

    /// POST /videocue/upload: reads the body (`first` = the part that came with the headers) to disk and answers
    /// through `reply`. Checks run on the HTTP queue, the file is written on the upload's own queue; the playlist
    /// is changed on the main thread.
    static func upload(_ conn: NWConnection, first: Data, headers: [String: String], query q: [String: String],
                       reply: @escaping (String, String) -> Void) {
        guard enabled else { return reply("404 Not Found", "the Video Cue inbox is off") }
        guard TalentAccess.keyMatches(q["key"], token: token) else { return reply("403 Forbidden", "invalid or expired link") }
        let n = apiInt(q["p"] ?? "") ?? 1
        guard let name = CueInbox.fileName(q["file"] ?? "") else { return reply("415 Unsupported Media Type", "only video, picture and audio files") }
        guard let size = Int(headers["content-length"] ?? ""), size > 0, size < 1 << 44 else { return reply("411 Length Required", "empty upload") }
        let editor = CueInbox.editorName(q["name"] ?? "")
        let note = CueInbox.note(q["note"] ?? "")
        // its own serial queue: disk writes and the final move never hold up the HTTP queue (Companion / API GO)
        let wq = DispatchQueue(label: "hongmix.inbox.upload", qos: .utility)
        wq.async {
            // 3.0.2: the player list belongs to the main thread
            guard let player = DispatchQueue.main.sync(execute: { VideoCueEngine.players.first { $0.number == n } }) else {
                return reply("404 Not Found", "no such Video Cue player")
            }
            let dir = (folder as NSString).appendingPathComponent(editor.isEmpty ? "Inbox" : editor)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            guard claim(Int64(size), free: freeSpace(dir)) else { return reply("507 Insufficient Storage", "not enough free space on the HongMix Mac") }
            var file: InboxFile
            do { file = try InboxFile(path: CueInbox.freePath(name, in: dir), size: size) }
            catch { release(Int64(size)); return reply("500 Internal Server Error", "can't write the file") }
            AppLog.info("Video Cue inbox: \(editor.isEmpty ? "?" : editor) sends \(name) (\(size / 1_000_000) MB)")

            // everything below runs on wq; `over` makes the end (done or abort) happen exactly once
            var over = false
            let timer = DispatchSource.makeTimerSource(queue: wq)
            func finish() -> Bool {
                if over { return false }
                over = true; timer.cancel(); release(Int64(size)); return true
            }
            /// Drops the upload: no .part file stays, its reserved bytes and speed share go back.
            func abort(_ why: String, _ status: String? = nil) {
                guard finish() else { return }
                file.cancel()
                AppLog.warn("Video Cue inbox: \(name) \(why) at \(file.written / 1_000_000) of \(size / 1_000_000) MB")
                if let status { reply(status, why) } else { conn.cancel() }
            }
            func done() {
                guard finish() else { return }
                let path = file.path
                DispatchQueue.main.async { player.addClips([path], toList: CueInbox.listName(editor: editor), note: note) }
                AppLog.info("Video Cue inbox: \((path as NSString).lastPathComponent) arrived")
                reply("200 OK", "ok")
            }
            var waitingSince: Double?    // a receive is out and nothing came back yet
            // about once a second: idle timeout, inbox still on, disk still above the floor (a recording may fill it)
            timer.setEventHandler {
                if over { return }
                refreshLive()
                if let w = waitingSince, CACurrentMediaTime() - w > idleTimeout { return abort("stalled") }
                guard enabled else { return abort("the Video Cue inbox was turned off", "503 Service Unavailable") }
                if !CueInbox.fits(size: size - file.written, free: freeSpace(dir), reserved: 0, floor: Int64(reserve)) {
                    abort("not enough free space on the HongMix Mac", "507 Insufficient Storage")
                }
            }
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.resume()
            refreshLive()
            var start = CACurrentMediaTime(), base = 0, rate = share
            func next(_ d: Data) {
                if over { return }
                do {
                    if !d.isEmpty, try file.write(d) { return done() }
                } catch {
                    return abort("can't write the file", "500 Internal Server Error")
                }
                // speed limit, the total for all running uploads: not reading makes TCP slow the sender down,
                // so the show keeps its network. A new share (uploads come and go, live on/off) counts from now.
                let now = CACurrentMediaTime(), r = share
                if r != rate { rate = r; start = now; base = file.written }
                let w = CueInbox.wait(bytes: file.written - base, elapsed: now - start, limit: rate)
                if w > 0.005 { return wq.asyncAfter(deadline: .now() + w) { receiveMore() } }
                receiveMore()
            }
            func receiveMore() {
                if over { return }
                waitingSince = CACurrentMediaTime()
                conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                    // the HTTP queue only hands the bytes over; writing happens on this upload's queue
                    wq.async {
                        if over { return }
                        waitingSince = nil
                        if let data, !data.isEmpty { return next(data) }
                        if isComplete || error != nil { return abort("cut off") }
                        next(Data())
                    }
                }
            }
            next(first)
        }
    }

    private static func page() -> String {
        let WL = WebRemote.WL
        return WebRemote.fill(html, [
            "title": WL("Video Cue 받은함"), "you": WL("이름 (받은함 재생 목록 이름으로 쓰입니다)"),
            "drop": WL("여기에 영상·사진·오디오 파일을 놓거나 눌러서 고르세요"),
            "sent": WL("전송됨 — 연출 쪽 Video Cue 목록에 있습니다"), "failed": WL("실패"),
            "ready": WL("업로드 대기 중"), "go": WL("업로드"),
            "done": WL("이미 업로드함"), "clear": WL("목록 지우기"),
            "note": WL("연출에게 남길 메모 (선택, 방송에는 나가지 않음)"),
        ])
    }

    private static let html = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>Video Cue Inbox</title>
<style>
:root{color-scheme:dark}button{touch-action:manipulation}@media(pointer:coarse){input,textarea,select{font-size:16px}}
*{box-sizing:border-box}body{margin:0;background:#151517;color:#eee;font:15px -apple-system,system-ui,sans-serif;padding:16px;max-width:700px;margin:auto}
h1{font-size:18px}label{color:#aaa;font-size:13px}
input[type=text]{width:100%;font:inherit;padding:10px;border-radius:8px;border:1px solid #333;background:#1f1f23;color:#fff;margin:4px 0 14px}
#drop{border:2px dashed #444;border-radius:12px;padding:40px 16px;text-align:center;color:#aaa;cursor:pointer}
#drop.over{border-color:#2f6fe0;color:#fff}
.f{background:#1f1f23;border-radius:8px;padding:10px;margin:8px 0}.f b{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.bar{height:6px;background:#333;border-radius:3px;margin-top:6px;overflow:hidden}.bar i{display:block;height:100%;width:0;background:#2f6fe0}
.ok i{background:#1f9d4c}.bad{color:#ff6b6b}.f small{color:#999;display:block;white-space:pre-wrap}h2{font-size:14px;color:#aaa;margin:24px 0 4px}h2 button{float:right;font:inherit;font-size:12px;border:0;background:#333;color:#ccc;border-radius:6px;padding:2px 8px;cursor:pointer}.f .x{float:right;border:0;background:#333;color:#fff;border-radius:6px;padding:2px 8px;cursor:pointer}
</style></head><body>
<h1 id="h"></h1>
<label id="lyou" for="name"></label><input type="text" id="name" maxlength="40" autocomplete="name">
<label id="lnote" for="note"></label><textarea id="note" maxlength="500" rows="2" style="width:100%;font:inherit;padding:10px;border-radius:8px;border:1px solid #333;background:#1f1f23;color:#fff;margin:4px 0 14px;resize:vertical"></textarea>
<div id="drop"></div><input type="file" id="pick" multiple accept="video/*,image/*,audio/*" style="display:none">
<button id="go" style="display:none;width:100%;font:600 17px -apple-system,system-ui,sans-serif;border:0;border-radius:10px;padding:14px;background:#2f6fe0;color:#fff;margin:12px 0 4px;cursor:pointer"></button>
<div id="list"></div>
<div id="donebox" style="display:none"><h2><span id="hdone"></span><button id="clr"></button></h2><div id="done"></div></div>
<script>
const T=__T__,$=id=>document.getElementById(id),Q=new URLSearchParams(location.search),K=Q.get('key')||'',P=Q.get('p')||'1';
const lang=document.documentElement.lang,t=k=>T[k][__LANGS__.indexOf(lang)]||T[k][1];
$('h').textContent=t('title')+(P!='1'?' · Video Cue '+P:'');$('lyou').textContent=t('you');$('drop').textContent=t('drop');
$('name').value=localStorage.getItem('hmInboxName')||'';$('name').oninput=()=>localStorage.setItem('hmInboxName',$('name').value);
let queue=Promise.resolve(),pending=[],active=0;onbeforeunload=e=>{if(active){e.preventDefault();e.returnValue=''}};
function rowFor(f){const row=document.createElement('div');row.className='f';row.innerHTML='<b></b><span></span><div class="bar"><i></i></div>';
 row.querySelector('b').textContent=f.name;$('list').prepend(row);return row}
// uploaded files, kept in this browser (newest first, at most 100)
let done=JSON.parse(localStorage.getItem('hmInboxDone')||'[]');
function showDone(){$('donebox').style.display=done.length?'block':'none';$('done').innerHTML='';
 done.forEach(d=>{const r=document.createElement('div');r.className='f ok';r.innerHTML='<b></b><small></small>';r.querySelector('b').textContent=d.file;
  r.querySelector('small').textContent=d.when+' · '+d.name+(d.note?'\n'+d.note:'');$('done').append(r)})}
function send(f,row,name,note){
 active++;queue=queue.then(()=>new Promise(res=>{const x=new XMLHttpRequest();const fin=res;res=()=>{active--;fin()};
  const u='/videocue/upload?'+new URLSearchParams({key:K,p:P,name,file:f.name,note});
  x.open('POST',u);x.upload.onprogress=e=>{if(e.lengthComputable)row.querySelector('i').style.width=(e.loaded/e.total*100)+'%'};
  x.onload=()=>{if(x.status==200){row.remove();
    done.unshift({file:f.name,name,note,when:new Date().toLocaleString([],{dateStyle:'short',timeStyle:'short'})});done=done.slice(0,100);
    localStorage.setItem('hmInboxDone',JSON.stringify(done));showDone()}
   else{row.querySelector('span').className='bad';row.querySelector('span').textContent=t('failed')+' ('+x.status+')'}res()};
  x.onerror=()=>{row.querySelector('span').className='bad';row.querySelector('span').textContent=t('failed');res()};x.send(f)}))}
// choose files first, name and note in any order; nothing is sent until Upload is clicked
function take(files){[...files].forEach(f=>{const r=rowFor(f);r.querySelector('span').textContent=t('ready');
 const x=document.createElement('button');x.className='x';x.textContent='×';x.onclick=()=>{pending=pending.filter(p=>p[0]!==f);r.remove();upd()};
 r.prepend(x);pending.push([f,r])});upd()}
function upd(){$('go').style.display=pending.length?'block':'none';$('go').textContent=t('go')+(pending.length>1?' ('+pending.length+')':'')}
function flush(){if(!pending.length)return;if(!$('name').value.trim()){$('name').style.borderColor='#ff6b6b';$('name').focus();return}
 // name and note go with these files; the form is cleared at once for the next upload (the name is remembered)
 const p=pending,name=$('name').value,note=$('note').value;pending=[];$('note').value='';upd();
 p.forEach(([f,r])=>{const x=r.querySelector('.x');if(x)x.remove();r.querySelector('span').textContent='';send(f,r,name,note)})}
$('go').onclick=flush;$('lnote').textContent=t('note');$('hdone').textContent=t('done');$('clr').textContent=t('clear');
$('clr').onclick=()=>{done=[];localStorage.removeItem('hmInboxDone');showDone()};showDone();
$('name').oninput=()=>{$('name').style.borderColor='';localStorage.setItem('hmInboxName',$('name').value)};
$('drop').onclick=()=>$('pick').click();$('pick').onchange=e=>{take(e.target.files);e.target.value=''};
$('drop').ondragover=e=>{e.preventDefault();$('drop').classList.add('over')};$('drop').ondragleave=()=>$('drop').classList.remove('over');
$('drop').ondrop=e=>{e.preventDefault();$('drop').classList.remove('over');take(e.dataTransfer.files)};
</script><!--__WAKE__--></body></html>
"""#
}
