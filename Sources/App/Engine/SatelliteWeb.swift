import Foundation
import Network

/// The pages a satellite opens (SatTool), on their own port while satellites are allowed: the same pages as the remote
/// links, but let in by the satellite's connection key and its rights, not by the links' keys, password or switches.
/// Everything outside SatTool.of is refused, so there is no way from here to the API, inputs or outputs.
enum SatelliteWeb {
    private static let text = "text/plain; charset=utf-8", html = "text/html; charset=utf-8", json = "application/json; charset=utf-8"

    /// HTTP queue. `body`: what came in after the headers.
    static func answer(_ conn: NWConnection, _ path: String, _ q: [String: String], headers: [String: String], body: Data, engine: SwitcherEngine?,
                       reply: @escaping (String, String, Data) -> Void) {
        func say(_ r: (String, String, String)) { reply(r.0, r.1, Data(r.2.utf8)) }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let s = SatelliteHost.shared.satellite(webKey: q["key"] ?? q["s"]), s.may(path), let engine else {
                    return say(("403 Forbidden", text, "not allowed"))
                }
                var q = q
                switch path {
                case "/stats": say(("200 OK", html, SatelliteStats.page()))
                case "/stats.json": say(("200 OK", json, SatelliteStats.state(engine)))
                case "/videocue/thumb":
                    q["key"] = VideoCueRemote.token
                    DispatchQueue.global(qos: .utility).async {
                        if let jpg = VideoCueRemote.thumb(q) { reply("200 OK", "image/jpeg", jpg) } else { say(("404 Not Found", text, "no thumbnail")) }
                    }
                case "/prompter/edit":
                    PrompterRemote.edit(conn, first: body, headers: headers, query: q, satellite: true) { say(($0, text, $1)) }
                default:
                    let r: (String, String, String)?
                    switch SatTool.of(path)?.tool {
                    case .talent: q["key"] = TalentCue.shared.linkToken; r = TalentRemote.route(path, q)
                    case .videocue: q["key"] = VideoCueRemote.token; r = VideoCueRemote.route(path, q)
                    case .mixer: q["key"] = AudioMixerRemote.token; r = AudioMixerRemote.route(path, q, engine)
                    case .prompter: r = PrompterRemote.route(path, q, satellite: s.operates)
                    default: r = nil
                    }
                    say(r ?? ("404 Not Found", text, "not found"))
                }
            }
        }
    }
}

/// Statistics for a satellite: how the main Mac, its inputs and its outputs are doing. Looking only.
@MainActor enum SatelliteStats {
    private static func row(_ name: String, _ value: String, _ level: Int = 0) -> [Any] { [name, value, level] }     // 0 fine, 1 look, 2 wrong, 3 off

    static func state(_ e: SwitcherEngine) -> String {
        let load = SystemLoad.shared, budget = e.format.frameDuration * 1000
        var mac: [[Any]] = [
            row(L("렌더 시간 (최대)"), String(format: "%.1f / %.1f ms", e.renderMsPeak, budget), e.renderMsPeak > budget ? 2 : 0),
            row(L("렌더러 드롭"), "\(e.droppedTicks)", e.droppedTicks > 0 ? 1 : 0),
            row("CPU", String(format: "%.0f %%", load.cpu), load.cpu > 90 ? 1 : 0),
        ]
        if let g = load.gpu { mac.append(row("GPU", String(format: "%.0f %%", g), g > 90 ? 1 : 0)) }
        let folder = (e.outputs.first { $0.config.kind == .record }?.config.recordFolder ?? "~/Movies") as NSString
        if let b = DiskSpace.cachedFreeBytes(at: folder.expandingTildeInPath) {
            mac.append(row(L("디스크 여유"), ByteCountFormatter.string(fromByteCount: b, countStyle: .file), b < 20_000_000_000 ? 2 : 0))
        }
        let inputs = e.inputs.filter { $0.isLiveSource || $0.kind == .audio }.map { i -> [Any] in
            let fps = i.video.stats.fps > 0 ? String(format: " · %.2f fps", i.video.stats.updateFPS) : ""
            return row(i.name, (i.signalLost ? L("신호 끊김") : i.status.isEmpty ? L("연결됨") : i.status) + fps, i.signalLost ? 2 : 0)
        }
        let outputs = e.outputs.map { o -> [Any] in
            let up = o.uptime.map { " · " + ClipMath.clock($0) } ?? ""
            return switch o.health {
            case .idle: row(o.config.name, L("꺼짐"), 3)
            case .connecting: row(o.config.name, L("연결 중"), 1)
            case .live: row(o.config.name, L("작동 중") + up, 0)
            case .failing: row(o.config.name, o.firstMessageLine.isEmpty ? L("오류") : o.firstMessageLine, 2)
            }
        }
        return WebRemote.json(["groups": [[L("진행 맥"), mac], [L("입력"), inputs], [L("출력"), outputs]]])
    }

    static func page() -> String { WebRemote.fill(html, ["lost": WebRemote.WL("연결 끊김")]) }

    private static let html = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8"><title>Statistics</title>
<style>
:root{color-scheme:dark}*{box-sizing:border-box}body{margin:0;background:#151517;color:#eee;font:14px -apple-system,system-ui,sans-serif;padding:14px}
#lost{display:none;color:#ff6b6b;font-weight:700;margin-bottom:8px}
#g{display:grid;grid-template-columns:repeat(auto-fit,minmax(300px,1fr));gap:14px;align-items:start}
section{background:#1f1f23;border-radius:10px;padding:12px}h2{font-size:13px;margin:0 0 8px;color:#aaa}
.r{display:flex;gap:9px;align-items:baseline;padding:5px 0;border-top:1px solid #2b2b30}
.r i{flex:none;width:9px;height:9px;border-radius:50%;background:#2fbf4f}.r.l1 i{background:#e0a030}.r.l2 i{background:#e04030}.r.l3 i{background:#555}
.r b{flex:1;min-width:0;overflow-wrap:anywhere}.r span{color:#bbb;text-align:right;font-variant-numeric:tabular-nums;overflow-wrap:anywhere;max-width:60%}.r.l2 span{color:#ff8a80}
</style></head><body><div id="lost" role="status"></div><div id="g"></div><script>
const T=__T__,$=id=>document.getElementById(id),K=new URLSearchParams(location.search).get('key')||'';
$('lost').textContent=T.lost[document.documentElement.lang=='en'?1:0];
function el(t,c,x){const e=document.createElement(t);if(c)e.className=c;if(x!=null)e.textContent=x;return e}
function draw(s){$('lost').style.display='none';$('g').replaceChildren(...s.groups.map(([n,rows])=>{const c=el('section');c.append(el('h2','',n));
 rows.forEach(([a,b,l])=>{const r=el('div','r l'+l);r.append(el('i'),el('b','',a),el('span','',b));c.append(r)});return c}))}
let busy=false;function poll(){if(busy)return;busy=true;const c=new AbortController(),tm=setTimeout(()=>c.abort(),2000);
 fetch('/stats.json?key='+K,{cache:'no-store',signal:c.signal}).then(r=>{if(!r.ok)throw 0;return r.json()}).then(draw)
 .catch(()=>{$('lost').style.display='block'}).finally(()=>{clearTimeout(tm);busy=false})}
poll();setInterval(poll,1000);
</script></body></html>
"""#
}
