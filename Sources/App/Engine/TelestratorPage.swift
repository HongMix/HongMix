import Foundation

/// The presenter's page (tablet or touch screen). It plays its own small copy of each fragment and draws at once; HongMix gets
/// the same positions and points and makes its own full-quality picture. The drawing code mirrors TeleInk: keep both in step.
enum TelestratorPage {
    static func html() -> String {
        let WL = WebRemote.WL
        return WebRemote.fill(page, [
            "pen": WL("펜"),
            "arrow": WL("화살표"),
            "line": WL("직선"),
            "circle": WL("원"),
            "spot": WL("스포트라이트"),
            "laser": WL("포인터"),
            "undo": WL("되돌리기"),
            "clear": WL("모두 지우기"),
            "keep": WL("그림 유지"),
            "flip": WL("반대쪽"),
            "clips": ["클립", "Clips"],
            "split": WL("나란히"),
            "edit": WL("편집"),
            "live": WL("경기"),
            "review": WL("다시 보기 화면"),
            "save": WL("순간 저장"),
            "last": WL("최근"),
            "noRec": WL("진행 맥에서 아직 녹화하지 않습니다"),
            "saved": WL("저장됨. 원하면 이름을 고르세요:"),
            "onAir": WL("방송 중"),
            "offAir": WL("방송 아님"),
            "lost": WL("연결 끊김, 다시 시도하는 중"),
            "locked": WL("진행자가 화면을 잠갔습니다"),
            "taken": WL("다른 화면이 넘겨받았습니다"),
            "takeOver": WL("여기서 계속"),
            "loading": WL("불러오는 중"),
            "making": WL("만드는 중…"),
            "failed": WL("실패"),
            "none": WL("아직 클립이 없습니다. 경기 탭에서 순간을 저장하거나 진행자에게 클립을 요청하세요."),
            "startHere": WL("여기서 시작"),
            "endHere": WL("여기서 끝"),
            "whole": WL("전체 클립"),
            "earlier": WL("순서 앞으로"),
            "later": WL("순서 뒤로"),
            "sure": WL("정말요?"),
            "done": WL("완료"),
            "play": WL("재생"),
            "stop": WL("일시정지"),
            "back": WL("한 프레임 뒤로"),
            "fwd": WL("한 프레임 앞으로"),
            "scrub": WL("탐색"),
            "drawing": WL("저장된 그림"),
            "size": WL("화면 배치 바꾸기"),
            "smoothing": WL("부드럽게 만드는 중"),
            "del": WL("삭제"),
            "wait": WL("잠시 후 다시 저장하세요"),
            "full": WL("진행 맥의 디스크 공간이 부족합니다"),
            "format": WL("녹화 형식이 MOV 또는 MP4여야 합니다"),
            "airClip": WL("방송 중이라 지울 수 없습니다"),
            "held": WL("방송이 먼저라 기다리는 중…"),
        ])
    }

    private static let page = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8"><title>Telestrator</title>
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover"><meta name="apple-mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-status-bar-style" content="black">
<style>
:root{color-scheme:dark;--k:60px;--acc:#4b50c8}*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{margin:0;height:100%;overflow:hidden;background:#111113;color:#f2f2f4;font:600 14px -apple-system,system-ui,sans-serif;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none;touch-action:none}
button{font:inherit;color:inherit;background:#2c2c32;border:0;border-radius:12px;min-width:var(--k);height:var(--k);padding:0 10px;display:inline-flex;flex-direction:column;align-items:center;justify-content:center;gap:3px;touch-action:none;cursor:pointer;flex:none}
button:active{filter:brightness(1.35)}button:focus-visible{outline:3px solid #fff;outline-offset:2px}button[aria-pressed=true]{background:var(--acc)}button:disabled{opacity:.35}
svg{width:26px;height:26px;fill:none;stroke:currentColor;stroke-width:2.2;stroke-linecap:round;stroke-linejoin:round}button small{font-size:11.5px;font-weight:600;line-height:1.1}
.g{display:flex;gap:6px;align-items:center}[hidden]{display:none!important}
#top{position:fixed;left:12px;right:12px;top:max(6px,env(safe-area-inset-top));height:36px;z-index:9;display:flex;gap:8px;align-items:center;pointer-events:none}#top>*{pointer-events:auto}
#top button{height:36px;min-width:44px;padding:0 14px;border-radius:9px;font-size:13.5px}#top svg{width:20px;height:20px}
#air,#net{padding:0 12px;height:30px;line-height:30px;border-radius:8px;font-size:13px}#air{margin-left:auto;background:#2c2c32;color:#b9b9c2}#air.on{background:#e0261c;color:#fff;font-weight:800}#net{background:#b3261e;color:#fff}
#stage{position:relative;background:#000;overflow:hidden;touch-action:none;cursor:crosshair}#stage video{position:absolute;top:0;height:100%;object-fit:contain;pointer-events:none}#stage.two video{object-fit:cover}
#stage canvas{position:absolute;inset:0;width:100%;height:100%;pointer-events:none}#stage p{position:absolute;left:0;right:0;bottom:6%;margin:0;text-align:center;pointer-events:none;text-shadow:0 1px 4px #000}
#colors button{min-width:48px;width:48px;padding:0;background:none}#colors i{width:32px;height:32px;border-radius:50%;background:var(--c);box-shadow:0 0 0 2px #0006}#colors [aria-pressed=true] i{box-shadow:0 0 0 3px #111113,0 0 0 6px #fff}
#play{min-width:calc(var(--k)*1.35);background:#f2f2f4;color:#111}#play svg{fill:currentColor}#speed button{min-width:48px;font-size:16px}
#strips{flex:1;display:flex;gap:10px;min-width:0}.strip{position:relative;flex:1;height:var(--k);margin-right:106px;touch-action:none;cursor:ew-resize;min-width:0}
.bar{position:absolute;left:0;right:0;bottom:12px;height:12px;border-radius:6px;background:#3a3a42;overflow:hidden}.bar i{display:block;height:100%;background:#8f94ff;width:0}
.head{position:absolute;bottom:3px;width:8px;height:30px;margin-left:-4px;border-radius:4px;background:#fff;pointer-events:none}time{position:absolute;right:-106px;bottom:9px;font-size:13px;font-variant-numeric:tabular-nums;color:#c9c9d1;pointer-events:none}
.mark{position:absolute;top:-8px;width:44px;min-width:44px;height:40px;margin-left:-22px;padding:0;background:none}.mark i{width:22px;height:22px;border-radius:50% 50% 50% 0;transform:rotate(-45deg);background:#ffd400;border:2px solid #111}
#clips{display:flex;gap:8px;min-height:0}.clip{position:relative;padding:0;overflow:hidden;width:142px;height:80px;background:#000 center/cover}.clip span{position:absolute;left:0;right:0;bottom:0;padding:12px 6px 5px;font-size:13px;text-align:left;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;background:linear-gradient(transparent,#000d)}
.clip[aria-pressed=true]{background-color:#000;background-size:cover;background-position:center;box-shadow:inset 0 0 0 4px #8f94ff}.clip[aria-current=true]{box-shadow:inset 0 0 0 4px #fff}
.clip b{position:absolute;right:5px;top:5px;background:#ffd400;color:#111;border-radius:9px;padding:1px 7px;font-size:12px}.clip em{position:absolute;left:0;top:0;height:4px;background:#8f94ff}
#menu{display:none;position:fixed;z-index:12;width:0;height:0}#menu.on{display:block}#menu:before{content:'';position:absolute;left:-168px;top:-168px;width:336px;height:336px;border-radius:50%;background:#111113d9;box-shadow:0 0 0 2px #fff3}
#menu button{position:absolute;width:66px;height:66px;margin:-33px;border-radius:50%;padding:0}#menu .c{width:48px;height:48px;min-width:48px;margin:-24px;background:var(--c)}#menu .c[aria-pressed=true]{box-shadow:0 0 0 3px #111,0 0 0 6px #fff}
#live{position:fixed;inset:0;z-index:7;background:#111113;display:flex;flex-direction:column;padding:50px 12px max(12px,env(safe-area-inset-bottom));gap:12px}#live img{flex:1;min-height:0;width:100%;object-fit:contain;background:#000;border-radius:8px}
#live>div{display:flex;gap:10px;align-items:center;justify-content:center;flex-wrap:wrap}#save{flex:1;max-width:560px;height:92px;background:#ffd400;color:#111;font-size:24px;font-weight:800;border-radius:18px}#labels button{height:52px;font-size:15px}
#say{min-height:20px;text-align:center;color:#c9c9d1}
#sheet{position:fixed;inset:0;z-index:11;background:#0009;display:grid;place-items:center}#sheet>div{background:#1f1f23;border-radius:18px;padding:18px;width:min(520px,calc(100vw - 24px));display:grid;gap:12px}
#sheet input{font:600 17px -apple-system,system-ui;padding:12px;border-radius:10px;border:0;background:#2c2c32;color:#fff;width:100%;user-select:text;-webkit-user-select:text}#sheet .g button{flex:1}#del{color:#ff8a80}
#veil{position:fixed;inset:0;z-index:20;background:#111113e0;display:grid;place-items:center;text-align:center;font-size:20px;padding:24px}#veil div{display:grid;gap:18px;justify-items:center}
/* tablet: everything in view, in a fixed place */
body[data-v=A]{display:grid;grid-template:minmax(0,1fr) auto auto/minmax(0,1fr) auto;gap:8px 12px;padding:calc(48px + env(safe-area-inset-top)) 12px max(10px,env(safe-area-inset-bottom))}
[data-v=A] #hold{display:grid;place-items:center;container-type:size}[data-v=A] #stage{width:min(100cqw,177.78cqh);aspect-ratio:16/9;border-radius:8px}
[data-v=A] #clips{flex-direction:column;overflow-y:auto;touch-action:pan-y;flex:1}[data-v=A] .clip{touch-action:pan-y}[data-v=A] #side{display:flex;flex-direction:column;gap:8px;min-height:0}[data-v=A] #trans,[data-v=A] #draw{grid-column:1/3;display:flex;align-items:center;gap:12px}
[data-v=A] #draw{justify-content:space-between}[data-v=A] #more,[data-v=A] #flip{display:none}#side>.g button{flex:1;min-width:0;height:48px;padding:0 4px}
/* large screen: the picture fills it, the keys within reach on one side */
[data-v=B]{--k:76px}[data-v=B] #hold{position:fixed;inset:0;display:grid;place-items:center;background:#000}[data-v=B] #stage{width:min(100vw,177.78vh);aspect-ratio:16/9}
[data-v=B] #draw{position:fixed;z-index:3;bottom:120px;right:16px;display:grid;grid-template-columns:auto auto;gap:8px;padding:10px;border-radius:20px;background:#111113b8}
[data-v=B].left #draw{right:auto;left:16px}[data-v=B] #tools,[data-v=B] #colors,[data-v=B] #acts{flex-direction:column}[data-v=B] #tools{grid-row:1/3}[data-v=B] #colors button{height:58px;width:var(--k)}[data-v=B] #colors i{width:40px;height:40px}[data-v=B] #acts{align-self:end}
[data-v=B] #trans{position:fixed;z-index:3;left:16px;right:16px;bottom:16px;display:flex;align-items:center;gap:12px;padding:10px 14px;border-radius:20px;background:#111113b8}
[data-v=B] #side{position:fixed;z-index:3;left:16px;bottom:120px;display:none;gap:8px;padding:10px;border-radius:20px;background:#111113e6;max-width:calc(100vw - 250px);align-items:center}[data-v=B] #clips{overflow-x:auto;touch-action:pan-x}[data-v=B] .clip{width:178px;height:100px;touch-action:pan-x}
[data-v=B].left #side{left:auto;right:16px}[data-v=B].clips #side{display:flex}[data-v=B] :is(#draw,#trans){transition:opacity .25s}[data-v=B].inking :is(#draw,#trans,#side,#top){opacity:.12;pointer-events:none}[data-v=B].rest :is(#draw,#trans){opacity:.5}
@media(max-height:820px){[data-v=B]{--k:60px}[data-v=B] #colors button{height:44px}}@media(max-width:1000px){[data-v=A]{--k:50px}#tools button{padding:0 5px}.clip{width:112px;height:63px}[data-v=A] #trans,[data-v=A] #draw{gap:8px}}
@media(prefers-reduced-motion:reduce){*{transition:none!important}}
</style></head><body data-v="A">
<div id="hold"><div id="stage"><p id="load"></p></div></div>
<div id="side"><div id="clips" role="group"></div><div class="g"><button id="cmp" aria-pressed="false"><small data-t="split"></small></button><button id="edit"><small data-t="edit"></small></button></div></div>
<div id="trans"><button id="play"></button><div class="g" id="steps"><button data-step="-1"><svg viewBox="0 0 24 24"><path d="M15 5l-8 7 8 7M19 5v14"/></svg></button><button data-step="1"><svg viewBox="0 0 24 24"><path d="M9 5l8 7-8 7M5 5v14"/></svg></button></div>
<div class="g" id="speed" role="group"></div><div id="strips"></div><button id="more" aria-pressed="false"><small data-t="clips"></small></button></div>
<div id="draw"><div class="g" id="tools" role="group"></div><div class="g" id="colors" role="group"></div>
<div class="g" id="acts"><button id="undo"><svg viewBox="0 0 24 24"><path d="M8 5L3 10l5 5M3 10h11a6 6 0 010 12h-2"/></svg><small data-t="undo"></small></button><button id="clear"><svg viewBox="0 0 24 24"><path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/></svg><small data-t="clear"></small></button>
<button id="keep" aria-pressed="false"><svg viewBox="0 0 24 24"><path d="M7 3h10l-2 7 4 4H5l4-4zM12 14v7"/></svg><small data-t="keep"></small></button><button id="flip"><svg viewBox="0 0 24 24"><path d="M7 8l-4 4 4 4M17 8l4 4-4 4M3 12h18"/></svg><small data-t="flip"></small></button></div></div>
<div id="live" hidden><img alt=""><div class="g" id="secs" role="group"></div><div><button id="save"></button></div><div id="labels"></div><div id="say" role="status"></div></div>
<div id="top"><button id="tLive" aria-pressed="false" data-t="live"></button><button id="tRev" aria-pressed="true" data-t="review"></button><button id="size"><svg viewBox="0 0 24 24"><path d="M4 9V4h5M20 15v5h-5M4 4l6 6M20 20l-6-6"/></svg></button><span id="air" role="status"></span><span id="net" role="status" hidden></span></div>
<div id="menu" role="menu"></div>
<div id="sheet" hidden><div role="dialog" aria-modal="true"><input id="nm" maxlength="80" autocomplete="off"><div class="g"><button id="inHere"><small data-t="startHere"></small></button><button id="outHere"><small data-t="endHere"></small></button><button id="whole"><small data-t="whole"></small></button></div>
<div class="g"><button data-move="-1"><small data-t="earlier"></small></button><button data-move="1"><small data-t="later"></small></button><button id="del"><small data-t="del"></small></button></div><button id="done"><small data-t="done"></small></button></div></div>
<div id="veil" hidden><div><span></span><button id="mine"><small data-t="takeOver"></small></button></div></div>
<script>
const TX=__T__,NL={pen:'Pen',arrow:'Pijl',line:'Lijn',circle:'Cirkel',spot:'Spotlight',laser:'Aanwijzer',undo:'Terug',clear:'Wis alles',keep:'Blijft staan',flip:'Andere kant',clips:'Fragmenten',split:'Naast elkaar',edit:'Bewerk',live:'Wedstrijd',review:'Bespreken',
 save:'Bewaar moment',last:'laatste',noRec:'De opname loopt nog niet op de regie-Mac',saved:'Bewaard. Kies een naam als je wilt:',onAir:'IN UITZENDING',offAir:'Niet in uitzending',lost:'Geen verbinding, ik probeer opnieuw',locked:'De regie heeft het scherm vergrendeld',
 taken:'Een ander scherm heeft het overgenomen',takeOver:'Hier verder',loading:'Laden',making:'Maken…',failed:'Mislukt',none:'Nog geen fragmenten. Bewaar een moment onder Wedstrijd, of vraag de regie om clips.',startHere:'Begin hier',endHere:'Eind hier',whole:'Hele clip',earlier:'Naar voren',later:'Naar achteren',del:'Verwijder',sure:'Zeker weten?',done:'Klaar',play:'Afspelen',stop:'Stilzetten',back:'Beeldje terug',fwd:'Beeldje vooruit',scrub:'Spoelen',drawing:'Bewaarde tekening',wait:'Even wachten en opnieuw bewaren',full:'Te weinig schijfruimte op de regie-Mac',format:'De opname moet MOV of MP4 zijn',airClip:'In uitzending: kan niet weg',held:'Wacht op de uitzending…',size:'Indeling wisselen',smoothing:'Vloeiend maken'},
 lang=(navigator.language||'').slice(0,2),t=k=>lang=='nl'&&NL[k]||(TX[k][__LANGS__.indexOf(lang)]||TX[k][1]);
const $=id=>document.getElementById(id),B=document.body,el=(h,p)=>{p.insertAdjacentHTML('beforeend',h);return p.lastElementChild},K=encodeURIComponent(new URLSearchParams(location.search).get('key')||'');
document.documentElement.lang=lang;document.querySelectorAll('[data-t]').forEach(e=>e.textContent=t(e.dataset.t));
const COL={yellow:'#ffd400',red:'#ff3b30',blue:'#1ea7ff',white:'#ffffff'},TOOLS={"pen": "<path d=\"M4 20l4-1L20 7l-3-3L5 16z\"/>", "arrow": "<path d=\"M4 20C6 11 11 7 19 6M13 3l7 3-4 6\"/>", "line": "<path d=\"M4 20L20 4\"/>", "circle": "<ellipse cx=\"12\" cy=\"12\" rx=\"9\" ry=\"7\"/>", "spot": "<circle cx=\"12\" cy=\"12\" r=\"4\"/><path d=\"M12 2v2M12 20v2M2 12h2M20 12h2M5 5l1.5 1.5M17.5 17.5L19 19M5 19l1.5-1.5M17.5 6.5L19 5\"/>", "laser": "<circle cx=\"16\" cy=\"8\" r=\"3\" fill=\"currentColor\"/><path d=\"M3 21l9-9\"/>"},svg=d=>`<svg viewBox="0 0 24 24">${d}</svg>`,store=(k,v)=>{try{if(v===undefined)return localStorage.getItem(k);localStorage.setItem(k,v)}catch(e){}};
/* ---- ink: same drawing as TeleInk in HongMix (keep both in step) ---- */
const dist=(a,b)=>Math.hypot(a[0]-b[0],a[1]-b[1]);
function oval(s,W,H){const x=s.pts.map(p=>p[0]*W),y=s.pts.map(p=>p[1]*H),l=Math.min(...x),r=Math.max(...x),a=Math.min(...y),b=Math.max(...y);let rx=(r-l)/2,ry=(b-a)/2;if(Math.max(rx,ry)<H*.025)rx=ry=H*.13;return[(l+r)/2,(a+b)/2,Math.max(rx,H*.02),Math.max(ry,H*.02)]}
function stroke(c,W,H,s,f){const w=H*.011,col=COL[s.color];c.lineCap=c.lineJoin='round';
 const twice=p=>{c.strokeStyle='rgba(0,0,0,.45)';c.lineWidth=w*1.7;p();c.stroke();c.strokeStyle=col;c.lineWidth=w;p();c.stroke()};
 if(s.tool=='circle'){const[x,y,rx,ry]=oval(s,W,H);return twice(()=>{c.beginPath();c.ellipse(x,y,rx,ry,0,-1.9,-1.9+2*Math.PI*f)})}
 let p=s.pts.map(a=>[a[0]*W,a[1]*H]);
 if(s.tool!='pen'){let n=0;for(let i=1;i<p.length;i++)n+=dist(p[i-1],p[i]);const a=p[0],b=p.at(-1);if(s.tool=='line'||n<1.07*dist(a,b))p=Array.from({length:25},(_,i)=>[a[0]+(b[0]-a[0])*i/24,a[1]+(b[1]-a[1])*i/24])}
 p=p.slice(0,Math.max(1,Math.ceil(p.length*f)));let head=null;
 if(s.tool=='arrow'&&dist(p[0],p.at(-1))>w*3){const tip=p.at(-1),z=w*5.2;let i=p.length-1;while(i>0&&dist(p[i],tip)<z)i--;const a=Math.atan2(tip[1]-p[i][1],tip[0]-p[i][0]),at=(d,o)=>[tip[0]-Math.cos(a)*d-Math.sin(a)*o,tip[1]-Math.sin(a)*d+Math.cos(a)*o];
  head=[tip,at(z,z*.56),at(z*.78,0),at(z,-z*.56)];p=p.slice(0,i+1);p.push(at(z*.8,0))}
 twice(()=>{c.beginPath();c.moveTo(...p[0]);for(let i=1;i<p.length-1;i++)c.quadraticCurveTo(...p[i],(p[i][0]+p[i+1][0])/2,(p[i][1]+p[i+1][1])/2);c.lineTo(...p.at(-1))});
 if(head){c.beginPath();head.forEach((h,i)=>i?c.lineTo(...h):c.moveTo(...h));c.closePath();c.strokeStyle='rgba(0,0,0,.45)';c.lineWidth=w*.7;c.stroke();c.fillStyle=col;c.fill()}}
const dim=document.createElement('canvas');
function ink(c,W,H,l,alpha,part){const f=i=>Math.max(0,Math.min(1,part*l.length-i)),sp=l.map((s,i)=>[s,f(i)]).filter(([s,k])=>s.tool=='spot'&&k>0);c.globalAlpha=alpha;
 if(sp.length){dim.width=W;dim.height=H;const d=dim.getContext('2d');d.fillStyle=`rgba(0,0,0,${.66*sp[0][1]})`;d.fillRect(0,0,W,H);d.globalCompositeOperation='destination-out';
  for(const[s]of sp){const[x,y,rx,ry]=oval(s,W,H),g=d.createRadialGradient(0,0,.84,0,0,1.08);g.addColorStop(0,'#000');g.addColorStop(1,'transparent');d.save();d.translate(x,y);d.scale(rx,ry);d.fillStyle=g;d.beginPath();d.arc(0,0,1.1,0,7);d.fill();d.restore()}c.drawImage(dim,0,0)}
 l.forEach((s,i)=>{if(s.tool!='spot'&&f(i)>0)stroke(c,W,H,s,f(i))});c.globalAlpha=1}
const cv=$('stage').appendChild(document.createElement('canvas'));let dirty=true,fade=null,shown=[],drawAt=0,trail=[];
function paint(){const now=performance.now(),r=$('stage').getBoundingClientRect(),k=Math.min(2,devicePixelRatio||1),W=Math.round(r.width*k),H=Math.round(r.height*k);if(cv.width!=W||cv.height!=H){cv.width=W;cv.height=H;dirty=true}
 const busy=fade||drawAt||trail.length;if(!busy&&!dirty||!W)return;dirty=!!busy;const c=cv.getContext('2d');c.clearRect(0,0,W,H);
 if(fade){const a=1-(now-fade.at)/260;if(a>0)ink(c,W,H,fade.l,a,1);else fade=null}
 let f=1;if(drawAt){f=(now-drawAt)/(380*Math.max(1,S.strokes.length));if(f>=1){f=1;drawAt=0}}ink(c,W,H,S.strokes,1,f);
 trail=trail.filter((p,i,a)=>now-p[2]<380||S.laser&&i==a.length-1);trail.forEach((p,i,a)=>{const q=(i+1)/a.length;c.globalAlpha=i==a.length-1?1:q*.5;c.fillStyle=COL[S.color];c.beginPath();c.arc(p[0]*W,p[1]*H,H*.016*(.3+.7*q),0,7);c.fill()});c.globalAlpha=1}

/* ---- the page plays its own small copies: scrubbing never waits for the network ---- */
let F=[];const by=id=>F.find(f=>f.id==id),blobs={},vids={},used=[];
/* a broken download goes on where it stopped, after a longer pause each time */
const part={};let miss=0;const later=()=>Math.min(30000,1500*2**Math.min(miss,5));
function fetchClip(id){if(blobs[id])return blobs[id].p;const b=blobs[id]={n:0,size:0};return b.p=(async()=>{const h=part[id]||={parts:[],n:0,total:0};const r=await fetch(`/telestrator/clip?key=${K}&id=${id}`,h.n?{headers:{Range:`bytes=${h.n}-`}}:{});
 const total=r.status==206?+(r.headers.get('content-range')||'').split('/')[1]:+r.headers.get('content-length')||0;if(r.status==416||r.status==206&&total!=h.total)delete part[id];if(!r.ok||!part[id])throw 0;
 if(r.status!=206){h.parts=[];h.n=0;h.total=total}const rd=r.body.getReader();
 for(;;){const{done,value}=await rd.read();if(done)break;h.parts.push(value);h.n+=value.length;b.size=h.n;b.n=h.n/(h.total||1);loading()}if(h.n<h.total)throw 0;miss=0;delete part[id];b.n=1;loading();tidy(id);return b.url=URL.createObjectURL(new Blob(h.parts,{type:'video/mp4'}))})().catch(()=>{delete blobs[id];setTimeout(preload,later());miss++})}
/* a tablet's memory: the clips not in use for longest make room, they load again when picked */
const evicted=new Set(),held=()=>Object.values(blobs).reduce((n,b)=>n+b.size,0);function tidy(keep){for(const id of Object.keys(blobs)){if(held()<35e7)break;if(id==keep||vids[id]||!blobs[id].url||S.panes.some(p=>p.id==id))continue;URL.revokeObjectURL(blobs[id].url);delete blobs[id];evicted.add(id)}}
let pre=false;async function preload(){if(pre)return;pre=true;for(;;){const f=F.find(f=>f.ready&&!blobs[f.id]&&!evicted.has(f.id));if(!f||held()>25e7)break;if(!await fetchClip(f.id))break}pre=false}
async function vid(id){if(vids[id])return vids[id];const u=await fetchClip(id);if(!u||!by(id))return;if(vids[id])return vids[id];const v=vids[id]=document.createElement('video');v.muted=v.playsInline=true;v.preload='auto';v.style.visibility='hidden';
 v.addEventListener('seeked',()=>{if(v.want!=null){const x=v.want;v.want=null;v.currentTime=x}});v.src=u;$('stage').insertBefore(v,cv);v.load();
 used.push(id);while(used.length>4){const o=used.findIndex(x=>!S.panes.some(p=>p.id==x));if(o<0)break;const x=used.splice(o,1)[0];vids[x].removeAttribute('src');vids[x].load();vids[x].remove();delete vids[x]}return v}
function seek(id,x){const v=vids[id];if(!v)return;if(v.seeking)v.want=x+.0015;else v.currentTime=x+.0015}
function loading(){const m=S.panes.map(p=>{const f=by(p.id);return!f?'':!f.ready?stateOf(f):vids[p.id]?'':t('loading')+' '+Math.round((blobs[p.id]?.n||0)*100)+' %'}).filter(Boolean)[0]||'';$('load').textContent=F.length?m:t('none')}
let again=0;
async function place(){const two=S.panes.length>1;$('stage').classList.toggle('two',two);loading();
 for(const id in vids){const i=S.panes.findIndex(p=>p.id==id),v=vids[id];v.style.visibility=i<0?'hidden':'visible';v.style.width=two?'calc(50% - 2px)':'100%';v.style.left=i>0?'calc(50% + 2px)':0;if(i<0)v.pause()}
 for(const p of S.panes)if(by(p.id)?.ready&&!vids[p.id]){if(!await vid(p.id)){clearTimeout(again);again=setTimeout(place,later());return}if(S.panes.includes(p)){seek(p.id,p.t);if(S.playing)run(p)}return place()}}

/* ---- state ---- */
const unsent=new Set();const S={panes:[],playing:false,rate:1,keep:false,tool:'pen',color:'yellow',strokes:[],laser:null},marks={},lastT={};let act=0,inkT=0,inkV=0,reveal=false,live=null;
const r4=x=>Math.round(x*1e4)/1e4,copy=l=>l.map(s=>({tool:s.tool,color:s.color,pts:s.pts.map(p=>p.slice())})),fr=p=>1/(by(p.id)?.fps||25),lo=p=>by(p.id)?.in||0,hi=p=>Math.max(lo(p),(by(p.id)?.out||0)-fr(p)/2);
/* ---- to HongMix: always the newest state, never a queue ---- */
let ws=null,open=false,listed=false,sent={};
function tx(o){if(open)ws.send(JSON.stringify(o,(k,v)=>typeof v=='number'?r4(v):v))}
function flush(){if(!open||!listed||ws.bufferedAmount>4096)return;
 const p=JSON.stringify([S.panes.map(p=>[p.id,S.playing?0:r4(p.t)]),S.playing,S.rate]);if(p!=sent.p){sent.p=p;tx({op:'play',panes:S.panes.map(p=>({id:p.id,t:p.t})),playing:S.playing,rate:S.rate})}
 if(inkV!=sent.v){sent.v=inkV;sent.n=S.strokes.at(-1)?.pts.length||0;tx({op:'ink',strokes:S.strokes,reveal});reveal=false}
 else if(live&&live!='laser'&&live.pts.length>sent.n){tx({op:'pts',from:sent.n,pts:live.pts.slice(sent.n)});sent.n=live.pts.length}
 const l=S.laser?S.laser.join():'';if(l!=sent.l){sent.l=l;tx({op:'laser',p:S.laser,color:S.color})}}
(function loop(){requestAnimationFrame(loop);clock();flush();paint()})();
const PAGE=(()=>{let p;try{p=sessionStorage.getItem('telePage')}catch(e){}p||=Math.random().toString(36).slice(2);try{sessionStorage.setItem('telePage',p)}catch(e){}return p})();
let seen=0;function connect(auto){veil();ws=new WebSocket(`${location.protocol=='https:'?'wss':'ws'}://${location.host}/telestrator/ws?key=${K}&page=${PAGE}&auto=${auto?1:0}`);const me=ws;
 me.onopen=()=>{open=true;listed=false;seen=performance.now();sent={};$('net').hidden=true;save()};me.onmessage=e=>{seen=performance.now();got(JSON.parse(e.data))};
 me.onclose=()=>{if(me!=ws)return;open=false;if(taken)return;$('net').hidden=false;$('net').textContent=t('lost');save();setTimeout(()=>connect(true),700)}}
setInterval(()=>{if(!open)return;tx({op:'ping'});if(performance.now()-seen>4000)ws.close()},1000);
let taken=false,locked=false,rec=false,ai={},heldId='',labels=[];const stateOf=f=>t(f.error?'failed':f.id==heldId?'held':'making');
function got(m){
 if(m.op=='hold'){if(!S.playing&&m.t.length==S.panes.length){S.panes.forEach((p,i)=>{if(Math.abs(inkT-p.t)<.001)inkT=m.t[i];p.t=lastT[p.id]=m.t[i];seek(p.id,p.t)});heads()}}
 else if(m.op=='clear'){S.strokes=[];live=null;inkV++;dirty=true;ui()}
 else if(m.op=='now'){if(!m.same)for(const id in marks)delete marks[id];if(!m.same)unsent.clear();if(!S.panes.length||!m.same&&m.panes.length){for(const id in vids)vids[id].pause();S.panes=m.panes;S.rate=m.rate;S.playing=m.playing;at=performance.now();live=null;S.strokes=m.strokes;for(const p of m.panes)lastT[p.id]=p.t;inkT=m.panes[0]?.t||0;S.keep=m.playing&&m.strokes.length>0;inkV++;dirty=true}} /* reloaded or another tablet: go on with what is on air */
 else if(m.op=='taken'){taken=true;veil()}
 else if(m.op=='busy'){if(m.why=='airClip'){$('del').firstChild.textContent=t('airClip');sure=0;$('sheet').hidden=false;return}fresh=null;$('say').textContent=t(m.why)}
 else if(m.op=='status'){if(locked&&!m.locked)sent={};locked=m.locked;rec=m.rec;ai=m.ai;heldId=m.held;$('air').className=m.onAir?'on':'';$('air').textContent=t(m.onAir?'onAir':'offAir');if(labels.join()!=m.labels.join()){labels=m.labels}save();veil();clips();loading()}
 else if(m.op=='list'){F=m.fragments;for(const f of F)marks[f.id]??=f.marks||[];for(const id of unsent)if(by(id))tx({op:'marks',id,marks:marks[id]});unsent.clear();
  for(const id in part)if(!by(id))delete part[id];
  for(const id in blobs)if(!by(id)){if(blobs[id].url)URL.revokeObjectURL(blobs[id].url);delete blobs[id];vids[id]?.remove();delete vids[id];const i=used.indexOf(id);if(i>=0)used.splice(i,1)}
  const n=S.panes.filter(p=>by(p.id));if(n.length!=S.panes.length){S.panes=n;act=0;S.playing=false;S.strokes=[];inkV++;dirty=true}
  if(!S.panes.length){const f=F.find(f=>f.ready);if(f)S.panes=[{id:f.id,t:f.in}]}
  listed=true;strips();place();clips();ui();preload()}}
function veil(){$('veil').hidden=!(taken||locked);$('veil').querySelector('span').textContent=t(taken?'taken':'locked');$('mine').hidden=!taken}
$('mine').onclick=()=>{taken=false;connect()};

/* ---- play ---- */
let at=0;function run(p){const v=vids[p.id];if(!v)return;v.playbackRate=S.rate;v.currentTime=p.t+.0015;if(p.t<hi(p))v.play().catch(()=>{})}
function clock(){if(!S.playing||!F.length)return;const now=performance.now(),d=(now-at)/1000*S.rate;at=now;for(const p of S.panes){p.t=Math.min(hi(p),p.t+d);lastT[p.id]=p.t;if(p.t>=hi(p))vids[p.id]?.pause()}heads();if(S.panes.every(p=>p.t>=hi(p)))pause()}
function pause(){if(!S.playing)return;S.playing=false;for(const p of S.panes){vids[p.id]?.pause();seek(p.id,p.t)}heads();ui()}
function play(){if(!S.panes.length)return;leave();if(S.panes.every(p=>p.t>=hi(p)-fr(p)))for(const p of S.panes)p.t=lo(p);S.playing=true;at=performance.now();S.panes.forEach(run);ui()}
function to(i,x){pause();const p=S.panes[i];if(!p)return;x=Math.max(lo(p),Math.min(hi(p),x));const f=by(p.id)?.fps||25;x=Math.floor((x+.0015)*f)/f;if(Math.abs(x-p.t)<.0005)return;leave();p.t=lastT[p.id]=x;seek(p.id,x);heads()}
/* a drawing belongs to its frame: it is kept as a pin on the bar */
function stash(){if(S.panes.length!=1||!S.strokes.length)return;const id=S.panes[0].id,l=marks[id]??=[],m=l.find(m=>Math.abs(m.t-inkT)<.01);if(m)m.strokes=copy(S.strokes);else if(l.length<40)l.push({t:inkT,strokes:copy(S.strokes)});keepMarks(id)}
function keepMarks(id){pins();if(!open||!listed)unsent.add(id);else tx({op:'marks',id,marks:marks[id]})}
function setInk(l){if(!l.length&&S.strokes.length)fade={l:S.strokes,at:performance.now()};S.strokes=l;live=null;inkV++;dirty=true;ui()}
function leave(){if(S.keep||!S.strokes.length)return;stash();setInk([])}
function recall(m){pause();leave();const p=S.panes[0];p.t=lastT[p.id]=inkT=m.t;seek(p.id,m.t);setInk(copy(m.strokes));reveal=true;drawAt=performance.now();heads()}
function pick(id){const i=S.panes.findIndex(p=>p.id==id);if(i>=0){act=i;return ui()}if(!by(id)?.ready)return;pause();leave();if(S.strokes.length)setInk([]);S.panes[S.panes.length?act:0]={id,t:lastT[id]??by(id).in};strips();place();ui()}

/* ---- on the picture ---- */
const pts=new Map();let jog=null,pen=false,hold=0,down=null;const pos=e=>{const r=$('stage').getBoundingClientRect();return[(e.clientX-r.left)/r.width,(e.clientY-r.top)/r.height]};
function begin(p){B.classList.add('inking');if(S.tool=='laser'){live='laser';S.laser=p;trail.push([...p,performance.now()]);return}
 if(!S.keep)pause();if(!S.strokes.length)inkT=S.panes[0].t;const s={tool:S.tool,color:S.color,pts:[p]};S.strokes.push(s);live=s;inkV++;dirty=true}
function drop(){if(live&&live!='laser'){S.strokes.pop();inkV++;dirty=true}S.laser=null;live=null;clearTimeout(hold);B.classList.remove('inking')}
function startJog(p){drop();pause();const i=S.panes.length>1&&p[0]>.5?1:0;jog={x:p[0],t:S.panes[i].t,i}}
$('stage').addEventListener('pointerdown',e=>{if(e.button||!S.panes.length)return;$('stage').setPointerCapture(e.pointerId);const p=pos(e);pts.set(e.pointerId,p);shut();if(e.pointerType=='pen')pen=true;
 if(pts.size==2||pen&&e.pointerType=='touch')return startJog(p); /* two fingers, or a finger next to a pencil: fine scrub */
 if(pts.size>2)return;down=[e.clientX,e.clientY];begin(p);if(live!='laser')hold=setTimeout(()=>{drop();menu(...down)},420)});
$('stage').addEventListener('pointermove',e=>{if(!pts.has(e.pointerId))return;const p=pos(e);pts.set(e.pointerId,p);
 if(jog){if([...pts.keys()].at(-1)==e.pointerId)to(jog.i,jog.t+(p[0]-jog.x)*4);return}
 if(down&&Math.hypot(e.clientX-down[0],e.clientY-down[1])>9)clearTimeout(hold);
 if(live=='laser'){S.laser=p;trail.push([...p,performance.now()]);return}if(!live)return;
 const l=e.getCoalescedEvents?.()??[];for(const c of l.length?l:[e]){const q=pos(c),z=live.pts.at(-1);if(live.pts.length<2900&&dist(q,z)>.002)live.pts.push(q)}dirty=true});
const up=e=>{if(!pts.delete(e.pointerId))return;clearTimeout(hold);down=null;if(!pts.size)jog=null;if($('menu').classList.contains('on'))document.elementFromPoint(e.clientX,e.clientY)?.closest('#menu button')?.click();
 if(live){flush();if(live=='laser')S.laser=null;else if(live.pts.length>(sent.n||0))inkV++;live=null;B.classList.remove('inking');ui()}};
$('stage').addEventListener('pointerup',up);$('stage').addEventListener('pointercancel',up);addEventListener('contextmenu',e=>e.preventDefault());

/* ---- keys ---- */
for(const k in TOOLS)el(`<button data-tool="${k}">${svg(TOOLS[k])}<small>${t(k)}</small></button>`,$('tools'));for(const k in COL)el(`<button data-color="${k}" aria-label="${k}" style="--c:${COL[k]}"><i></i></button>`,$('colors'));
for(const[r,n]of[[1,'1×'],[.5,'½'],[.25,'¼']])el(`<button data-rate="${r}">${n}</button>`,$('speed'));
document.querySelector('[data-step="-1"]').setAttribute('aria-label',t('back'));document.querySelector('[data-step="1"]').setAttribute('aria-label',t('fwd'));$('size').setAttribute('aria-label',t('size'));
const undo=()=>{S.strokes.pop();live=null;inkV++;dirty=true;ui()},wipe=()=>{const id=S.panes[0]?.id;setInk([]);if(id&&marks[id]&&S.panes.length==1){const n=marks[id].filter(m=>Math.abs(m.t-inkT)>.01);if(n.length!=marks[id].length){marks[id]=n;keepMarks(id)}}};
$('undo').onclick=undo;$('clear').onclick=wipe;$('play').onclick=()=>S.playing?pause():play();$('keep').onclick=()=>{S.keep=!S.keep;ui()};$('flip').onclick=()=>{B.classList.toggle('left');store('teleLeft',B.classList.contains('left')?1:'')};$('more').onclick=()=>{B.classList.toggle('clips');ui()};
$('cmp').onclick=()=>{pause();leave();if(S.panes.length>1){S.panes=[S.panes[act]];act=0}else{const f=F.find(f=>f.ready&&f.id!=S.panes[0]?.id);if(!f||!S.panes.length)return;S.panes.push({id:f.id,t:lastT[f.id]??f.in});act=1}if(S.strokes.length)setInk([]);strips();place();ui()};
document.addEventListener('click',e=>{const b=e.target.closest('button');if(!b)return;const d=b.dataset;if(d.tool)S.tool=d.tool;else if(d.color)S.color=d.color;else if(d.rate){S.rate=+d.rate;for(const p of S.panes)if(vids[p.id])vids[p.id].playbackRate=S.rate}else if(d.clip)return pick(d.clip);else if(d.step)return S.panes.forEach((p,i)=>to(i,p.t+d.step*fr(p)));else return;ui()});
addEventListener('keydown',e=>{if(e.target.tagName=='INPUT')return;const k=e.key,x=Object.keys(TOOLS)[+k-1];if(k==' '){e.preventDefault();$('play').onclick()}else if(k=='ArrowLeft'||k=='ArrowRight')S.panes.forEach((p,i)=>to(i,p.t+(k=='ArrowLeft'?-1:1)*fr(p)));else if(k=='z')undo();else if(x){S.tool=x;ui()}});
function menu(x,y){const m=$('menu');x=Math.max(180,Math.min(innerWidth-180,x));y=Math.max(180,Math.min(innerHeight-180,y));m.style.left=x+'px';m.style.top=y+'px';m.replaceChildren();const put=(b,r,a)=>{b.style.left=Math.cos(a)*r+'px';b.style.top=Math.sin(a)*r+'px';b.setAttribute('role','menuitem')};
 [...Object.keys(TOOLS).map(k=>[`data-tool="${k}" aria-pressed="${S.tool==k}"`,svg(TOOLS[k]),t(k)]),['data-m="undo"',$('undo').querySelector('svg').outerHTML,t('undo')],['data-m="clear"',$('clear').querySelector('svg').outerHTML,t('clear')]].forEach(([a,s,n],i)=>put(el(`<button ${a}>${s}<small>${n}</small></button>`,m),126,-Math.PI/2+i*Math.PI/4));
 Object.keys(COL).forEach((k,i)=>put(el(`<button class="c" data-color="${k}" aria-label="${k}" aria-pressed="${S.color==k}" style="--c:${COL[k]}"></button>`,m),50,-Math.PI*.75+i*Math.PI/2));m.classList.add('on')}
const shut=()=>$('menu').classList.remove('on');$('menu').addEventListener('click',e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.m=='undo')undo();if(b.dataset.m=='clear')wipe();if(b.dataset.color)for(const c of $('menu').querySelectorAll('.c'))c.setAttribute('aria-pressed',c==b);else shut()});

/* ---- bars, fragments ---- */
let sk='';function strips(){const k=S.panes.map(p=>p.id+lo(p)+hi(p)).join();if(k!=sk){sk=k;$('strips').replaceChildren();S.panes.forEach((p,i)=>{const s=el('<div class="strip" role="slider" tabindex="0"><div class="bar"><i></i></div><div class="head"></div><time></time></div>',$('strips'));s.setAttribute('aria-label',t('scrub'));
 const go=e=>{const r=s.getBoundingClientRect(),q=S.panes[i];to(i,lo(q)+Math.max(0,Math.min(1,(e.clientX-r.left)/r.width))*(hi(q)-lo(q)))};s.onpointerdown=e=>{if(e.target.closest('.mark'))return;s.setPointerCapture(e.pointerId);act=i;ui();go(e)};s.onpointermove=e=>{if(s.hasPointerCapture(e.pointerId))go(e)}})}pins();heads()}
function pins(){document.querySelectorAll('.mark').forEach(m=>m.remove());if(S.panes.length==1){const p=S.panes[0];for(const m of marks[p.id]||[]){if(m.t<lo(p)-.01||m.t>hi(p)+.01)continue;const b=el('<button class="mark"><i></i></button>',$('strips').firstChild);b.setAttribute('aria-label',t('drawing'));b.style.left=(m.t-lo(p))/(hi(p)-lo(p)||1)*100+'%';b.onclick=()=>recall(m)}}clips()}
const sec=x=>x.toFixed(1).replace('.',/nl|fr|es|pl/.test(lang)?',':'.');
function heads(){document.querySelectorAll('.strip').forEach((s,i)=>{const p=S.panes[i];if(!p)return;const d=hi(p)-lo(p)||1,f=(p.t-lo(p))/d*100+'%';s.querySelector('.bar i').style.width=s.querySelector('.head').style.left=f;s.querySelector('time').textContent=sec(p.t-lo(p))+' / '+sec(d)+' s';s.setAttribute('aria-valuemax',d.toFixed(2));s.setAttribute('aria-valuenow',(p.t-lo(p)).toFixed(2))})}
function clips(){const c=$('clips');F.forEach((f,i)=>{let b=[...c.children].find(b=>b.dataset.clip==f.id);if(!b){b=el('<button class="clip"><span></span></button>',c);b.dataset.clip=f.id}if(c.children[i]!=b)c.insertBefore(b,c.children[i]);
  if(f.ready&&!b.style.backgroundImage)b.style.backgroundImage=`url("/telestrator/thumb?key=${K}&id=${f.id}")`;b.firstChild.textContent=f.ready?f.name:stateOf(f);b.title=f.error||f.name;b.disabled=!f.ready;b.querySelector('b')?.remove();const n=(marks[f.id]||[]).length;if(n)el(`<b>${n}</b>`,b);
  b.querySelector('em')?.remove();if(ai[f.id]>=0){const e=el('<em></em>',b);e.style.width=ai[f.id]*100+'%';e.title=t('smoothing')}});while(c.children.length>F.length)c.lastChild.remove();press()}
function press(){const on=(q,f)=>document.querySelectorAll(q).forEach(b=>b.setAttribute('aria-pressed',f(b)));on('#tools button',b=>b.dataset.tool==S.tool);on('#colors button',b=>b.dataset.color==S.color);on('#speed button',b=>+b.dataset.rate==S.rate);on('.clip',b=>S.panes.some(p=>p.id==b.dataset.clip));on('#secs button',b=>+b.dataset.sec==secs);
 for(const b of $('clips').children)b.setAttribute('aria-current',S.panes.length>1&&S.panes[act]?.id==b.dataset.clip)}
function ui(){press();$('keep').setAttribute('aria-pressed',S.keep);$('cmp').setAttribute('aria-pressed',S.panes.length>1);$('cmp').disabled=F.filter(f=>f.ready).length<2;$('edit').disabled=$('play').disabled=!S.panes.length;$('more').setAttribute('aria-pressed',B.classList.contains('clips'));$('undo').disabled=$('clear').disabled=!S.strokes.length;
 $('play').innerHTML=svg(S.playing?'<path d="M7 5h3v14H7zM14 5h3v14h-3z"/>':'<path d="M7 4l13 8-13 8z"/>');$('play').setAttribute('aria-label',t(S.playing?'stop':'play'))}
/* edit one fragment */
const cur=()=>S.panes[act]&&by(S.panes[act].id);let sure=0;$('edit').onclick=()=>{const f=cur();if(!f)return;pause();$('nm').value=f.name;$('del').firstChild.textContent=t('del');sure=0;$('sheet').hidden=false};
const name=()=>{const f=cur();if(f&&$('nm').value.trim()&&$('nm').value!=f.name)tx({op:'name',id:f.id,name:$('nm').value})},shutSheet=()=>{name();$('sheet').hidden=true};$('done').onclick=shutSheet;$('sheet').onclick=e=>{if(e.target==$('sheet'))shutSheet()};$('nm').onkeydown=e=>{if(e.key=='Enter')shutSheet()};
$('inHere').onclick=()=>{const f=cur();tx({op:'trim',id:f.id,a:S.panes[act].t,b:f.out});shutSheet()};$('outHere').onclick=()=>{const f=cur();tx({op:'trim',id:f.id,a:f.in,b:S.panes[act].t+1/f.fps});shutSheet()};$('whole').onclick=()=>{const f=cur();tx({op:'trim',id:f.id,a:0,b:f.dur});shutSheet()};
document.querySelectorAll('[data-move]').forEach(b=>b.onclick=()=>{const l=F.map(f=>f.id),i=l.indexOf(cur().id),j=i+ +b.dataset.move;if(j<0||j>=l.length)return;[l[i],l[j]]=[l[j],l[i]];tx({op:'order',ids:l})});
$('del').onclick=()=>{if(!sure){sure=1;$('del').firstChild.textContent=t('sure');return}$('sheet').hidden=true;tx({op:'remove',id:cur().id})};
/* follow the match, save moments */
let secs=10,newest=null,lk='';for(const s of[10,20,30,60])el(`<button data-sec="${s}">${t('last')} ${s} s</button>`,$('secs')).onclick=()=>{secs=s;save();press()};
function mode(on){$('live').hidden=!on;$('tLive').setAttribute('aria-pressed',on);$('tRev').setAttribute('aria-pressed',!on);const i=$('live').querySelector('img');if(on){pause();i.src=`/telestrator/live?key=${K}&n=${Date.now()}`}else i.src='data:,';save()}
$('tLive').onclick=()=>mode(true);$('tRev').onclick=()=>mode(false);$('live').querySelector('img').onerror=()=>{if(!$('live').hidden)setTimeout(()=>{if(!$('live').hidden)mode(true)},1500)};
let fresh=null;$('save').onclick=()=>{fresh=new Set(F.map(f=>f.id));tx({op:'moment',seconds:secs});$('save').style.filter='brightness(1.3)';setTimeout(()=>$('save').style.filter='',250)};
function save(){$('save').textContent=t('save');$('save').disabled=!rec||!open;if(fresh){const f=F.find(f=>!fresh.has(f.id));if(f){newest=f.id;fresh=null}}const f=newest&&by(newest);$('say').textContent=!open?t('lost'):!rec?t('noRec'):f?t('saved'):'';
 const k=(f?f.id:'')+labels.join();if(k!=lk){lk=k;$('labels').replaceChildren();if(f)for(const n of labels){const b=el('<button></button>',$('labels'));b.textContent=n;b.onclick=()=>{tx({op:'name',id:f.id,name:n+' '+f.name.replace(/^.* (?=\d+:)/,'')});newest=null;save()}}}}
/* tablet or large screen */
function layout(v){B.dataset.v=v;dirty=true}layout(store('teleV')||(innerWidth/innerHeight>1.7&&innerWidth>1500?'B':'A'));if(store('teleLeft'))B.classList.add('left');$('size').onclick=()=>{const v=B.dataset.v=='A'?'B':'A';store('teleV',v);layout(v)};
let rest;addEventListener('pointerdown',()=>{B.classList.remove('rest');clearTimeout(rest);rest=setTimeout(()=>B.classList.add('rest'),6000)},true);
ui();loading();connect();
</script><!--__WAKE__--></body></html>
"""#
}
