import tlib, time, re, subprocess
from tlib import api, rec
C="Chromium OOP (2.9.6)"
x=tlib.state(); f=re.search(r'<inputStats number="7"[^>]*measuredFps="([\d.]+)"',x)
host=subprocess.run(["pgrep","-f","HongMix Web Host"],capture_output=True,text=True).stdout.split()
rec(C,"chromiumOutOfProcess=on: Web Host process runs, saved browser input frames", bool(host) and float(f.group(1))>25, f"host pids={host} fps={f.group(1)}")
s,t=api("AddInput", value="Browser|http://127.0.0.1:8767/page.html?b=2"); time.sleep(8)
x=tlib.state(); n=re.findall(r'number="(\d+)" type="Browser"',x)[-1]; f=re.search(rf'<inputStats number="{n}"[^>]*measuredFps="([\d.]+)"[^>]*status="([^"]*)"',x)
rec(C,"Browser input added at runtime (OOP) frames arrive", s==200 and float(f.group(1))>25, f"input {n} {f.groups()}")
s,t=api("BrowserNavigate", input=n, value="http://127.0.0.1:8767/page.html?b=3"); time.sleep(4); x=tlib.state(); f=re.search(rf'<inputStats number="{n}"[^>]*measuredFps="([\d.]+)"',x)
rec(C,"BrowserNavigate (OOP) keeps frames", s==200 and float(f.group(1))>25, f.group(1))
# kill web host -> app survives?
api("StartExternal"); time.sleep(5)
# replay transitions
R="Replay transitions (2.9.6)"
api("CutDirect", input="2"); api("Play", input="2")
api("ReplaySetSource", input="2", value="1"); api("ReplayStartRecording"); time.sleep(12)
api("ReplayMarkInOut", value="3"); time.sleep(1); api("ReplaySetSpeed", value="1")
ra=int(tlib.ensure_replay_inputs() or 0)
s,t=api("ReplayPlayLastEventToOutput")
seen=[]
for k in range(30):
    x=tlib.state(); a=int(re.search(r'<active>(\d+)',x).group(1)); seen.append(a); time.sleep(0.25)
rec(R,"Mix in (1 s) -> Replay A on Program", s==200 and ra in seen, f"active seq={seen[:12]}...")
for k in range(40):
    x=tlib.state(); a=int(re.search(r'<active>(\d+)',x).group(1)); seen.append(a); time.sleep(0.5)
rec(R,"Auto return via Stinger 1 back to camera", seen[-1]==2, f"tail={seen[-15:]}")
api("ReplayStopRecording")
print("crashes", tlib.crashes(), "alive", tlib.alive())
