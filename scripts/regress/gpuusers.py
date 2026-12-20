#!/usr/bin/env python3
"""3.0.2 QC: which program used the GPU, and when. Reads the GPU driver's own per-program totals (ioreg); no capture, no extra rights.
  gpuusers.py log <out.txt> [every=1]          runs until stopped; a line per sample: <uptime s> <pid:name:GPU ms since the last sample> ...
  gpuusers.py at <log.txt> <file-gpu.txt|seconds,...>    who used it around each slow picture, beside the usual"""
import bisect, collections, os, re, statistics, subprocess, sys, time
if sys.argv[1] == "log":
    every = float(dict(x.split("=") for x in sys.argv[3:]).get("every", 1)); last = {}; f = open(sys.argv[2], "w"); os.nice(10)
    while True:
        t = time.clock_gettime(time.CLOCK_UPTIME_RAW); x = subprocess.run(["ioreg", "-r", "-d1", "-w0", "-c", "AGXDeviceUserClient"], capture_output=True, text=True, errors="replace").stdout; now = collections.Counter()
        for c in x.split("+-o ")[1:]:
            w = re.search(r'IOUserClientCreator" = "pid (\d+), ([^"]*)"', c)
            if w: now[w.group(1) + ":" + w.group(2).replace(" ", "_")] += sum(map(int, re.findall(r'accumulatedGPUTime"=(\d+)', c)))
        if last: f.write("%.3f %s\n" % (t, " ".join("%s:%.2f" % (k, (v - last.get(k, 0)) / 1e6) for k, v in now.most_common() if v > last.get(k, 0)))); f.flush()
        last = now; time.sleep(max(.05, every - (time.clock_gettime(time.CLOCK_UPTIME_RAW) - t)))
rows = [(float(l.split()[0]), {x.rsplit(":", 1)[0].split(":", 1)[1]: float(x.rsplit(":", 1)[1]) for x in l.split()[1:]}) for l in open(sys.argv[2]) if l.strip()]; T = [t for t, _ in rows]
at = [float(m) for m in re.findall(r"^SLOW(?:-PICTURE ended)? at ([\d.]+)", open(sys.argv[3]).read(), re.M)] if os.path.exists(sys.argv[3]) else [float(x) for x in sys.argv[3].split(",") if x]
names = collections.Counter(); [names.update(d) for _, d in rows]; usual = {n: statistics.median(d.get(n, 0) for _, d in rows) for n in names}
print("samples", len(rows), "usual GPU ms per sample", {n: round(usual[n], 1) for n, _ in names.most_common(6)})
for a in at:
    i = bisect.bisect_left(T, a)      # the sample that ends just after it holds what ran then
    if not 0 < i < len(T): print("%.3f outside the log" % a); continue
    d = rows[i][1]; more = sorted(((v - usual[n], n, v) for n, v in d.items()), reverse=True)[:4]; print("%.3f" % a, "more than usual:", [(n, round(v, 1), "usual %.1f" % usual[n]) for e, n, v in more if e > 1] or "nobody")
