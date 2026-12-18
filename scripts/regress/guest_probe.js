// QC: what a Remote Guest receives — runs against a headless Chrome (--remote-debugging-port) that has the return
// feed link open. Every 5 s: video frames received, size, codec; at the end a screenshot of the page.
// Usage: node guest_probe.js <port> <seconds> <screenshot.png>
const [port, secs, png] = process.argv.slice(2);
const fs = require("fs");

async function target() {
  for (let i = 0; i < 40; i++) {
    try {
      const l = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
      const p = l.find(t => t.type === "page");
      if (p) return p.webSocketDebuggerUrl;
    } catch (e) {}
    await new Promise(r => setTimeout(r, 500));
  }
  throw new Error("no page");
}

const probe = `(async () => {
  const v = [...document.querySelectorAll("video")].find(x => x.videoWidth > 0) || document.querySelector("video");
  const out = { frames: 0, w: 0, h: 0, codec: "" };
  if (v) {
    out.w = v.videoWidth; out.h = v.videoHeight;
    const q = v.getVideoPlaybackQuality ? v.getVideoPlaybackQuality() : null;
    out.frames = q ? q.totalVideoFrames : 0;
  }
  try {
    const pcs = (typeof session !== "undefined" && session.rpcs) ? Object.values(session.rpcs) : [];
    for (const r of pcs) {
      const s = await r.getStats();
      s.forEach(x => {
        if (x.type === "inbound-rtp" && x.kind === "video" && x.codecId && s.get(x.codecId)) out.codec = s.get(x.codecId).mimeType;
      });
    }
  } catch (e) {}
  return JSON.stringify(out);
})()`;

(async () => {
  const ws = new WebSocket(await target());
  let id = 0; const wait = {};
  ws.onmessage = m => { const d = JSON.parse(m.data); if (wait[d.id]) { wait[d.id](d.result); delete wait[d.id]; } };
  await new Promise(r => ws.onopen = r);
  const call = (method, params = {}) => new Promise(r => { const i = ++id; wait[i] = r; ws.send(JSON.stringify({ id: i, method, params })); });
  const t0 = Date.now();
  while (Date.now() - t0 < secs * 1000) {
    const r = await call("Runtime.evaluate", { expression: probe, awaitPromise: true, returnByValue: true });
    console.log(JSON.stringify({ t: Math.round((Date.now() - t0) / 1000), ...JSON.parse((r && r.result && r.result.value) || "{}") }));
    await new Promise(r => setTimeout(r, 5000));
  }
  const s = await call("Page.captureScreenshot", { format: "png" });
  if (s && s.data) fs.writeFileSync(png, Buffer.from(s.data, "base64"));
  ws.close();
  process.exit(0);
})().catch(e => { console.log(JSON.stringify({ error: String(e) })); process.exit(1); });
