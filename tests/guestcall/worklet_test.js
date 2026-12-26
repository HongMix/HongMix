// The queue of the sound returned to guests (the worklet in GuestReturn.swift): long after a hiccup, it comes back to about 50 ms
// without a click.   node tests/guestcall/worklet_test.js
const fs = require('fs'), path = require('path');
const src = fs.readFileSync(path.join(__dirname, '../../Sources/App/Engine/GuestReturn.swift'), 'utf8');
global.AudioWorkletProcessor = class { constructor() { this.port = {}; } };
let P; global.registerProcessor = (_, c) => { P = c; };
eval(src.match(/const worklet = `([\s\S]*?)`;/)[1]);

let failed = 0;
const slope = 2 * Math.PI * 440 / 48000;
function run(start, below) {
  const p = new P(), out = [[new Float32Array(128), new Float32Array(128)]];
  let t = 0, owe = 0, last = null, step = 0, sides = 0, quiet = 0;
  const feed = n => { const b = new Float32Array(n * 2);
    for (let i = 0; i < n; i++, t++) { b[i * 2] = Math.sin(t * slope); b[i * 2 + 1] = -b[i * 2]; } p.port.onmessage({ data: b }); };
  feed(start);
  for (let k = 0; k < 375 * 70; k++) {            // 70 s
    for (owe += 128; owe >= 960; owe -= 960) feed(960);
    p.process(null, out);
    for (let i = 0; i < 128; i++) { const v = out[0][0][i];
      if (last !== null) step = Math.max(step, Math.abs(v - last)); last = v;
      if (Math.abs(v + out[0][1][i]) > 1e-6) sides++; }
  }
  const ok = p.size <= below && p.size > 900 && step < slope * 1.02 && sides === 0;
  console.log(`${ok ? 'ok  ' : 'FAIL'} starts with ${start / 48} ms: ${(p.size / 48).toFixed(0)} ms after 70 s, largest step ${step.toFixed(4)} (sine ${slope.toFixed(4)})`);
  if (!ok) failed++;
}
run(14000, 3600); run(6000, 3600); run(1200, 1200);
process.exit(failed ? 1 : 0);
