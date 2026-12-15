import tlib, time, re
from tlib import api, rec, REG
x=tlib.state()
api("StartExternal"); time.sleep(8); x=tlib.state()
# 3.0.0: compared with the count saved before the relaunch (inputs-before-relaunch.txt), else the 2.9.6 project size
import os
cf=os.path.join(tlib.T, "inputs-before-relaunch.txt"); want=int(open(cf).read()) if os.path.exists(cf) else 18
got=len(re.findall(r'<input key',x)); rec("Project","Relaunch restores project (all inputs + 2 replay)", got==want, f"{got} of {want}")
f=re.search(r'<inputStats number="7"[^>]*measuredFps="([\d.]+)"',x); rec("Inputs","Browser (Chromium in-process after relaunch) frames", float(f.group(1))>25, f.group(1))
# NDI UYVY (3.0.0: the NDI input found by type; numbers shift when an earlier AddInput succeeds)
NDI=re.search(r'number="(\d+)" type="NDI"',x).group(1)
f=re.search(rf'<inputStats number="{NDI}"[^>]*measuredFps="([\d.]+)"[^>]*status="([^"]*)"',x)
rec("NDI","ndiReceiveUYVY=on: NDI input frames", f and float(f.group(1))>25, f.groups() if f else x[:100])
s,t=api("NDIReconnect", input=NDI); time.sleep(6); x=tlib.state(); f=re.search(rf'<inputStats number="{NDI}"[^>]*measuredFps="([\d.]+)"',x)
rec("NDI","UYVY + NDIReconnect frames return", s==200 and float(f.group(1))>25, f.group(1))
api("SnapshotInput", input=NDI, value=REG+"/ndi_uyvy.png")
# mute-only
api("CutDirect", input="2"); api("Play", input="2"); api("LoopOn", input="2"); time.sleep(3)
_,a=tlib.wait_silent(lambda: tlib.meter("busA")); x=tlib.state(); m=tlib.meter("master", x)
i2=re.search(r'<input key="[^"]*" number="2"[^>]*>',x).group(0)
rec("Audio","mixerMuteOnly: input muted on Bus A only -> Master has sound, Bus A silent", m>0.01 and a<0.003, "master=%s busA=%s %s" % (m,a,i2[-200:]))
api("SnapshotView", value=f"rename-2,{REG}/x.png")
# replay transitions
api("ReplaySetSource", input="2", value="1"); api("ReplayStartRecording"); time.sleep(12)
api("ReplayMarkInOut", value="4"); time.sleep(1)
api("ReplaySetSpeed", value="0.5")
ra=int(tlib.ensure_replay_inputs() or 0)
s,t=api("ReplayPlayLastEventToOutput"); time.sleep(2.5); x=tlib.state(); act=int(re.search(r'<active>(\d+)',x).group(1))
rec("Replay","ReplayPlayLastEventToOutput (Replay A input exists, slow 0.5)", s==200 and act==ra, f"{t[:60]} active={act} replayA={ra}")
time.sleep(4); api("CutDirect", input="2"); time.sleep(1)
# replay transition settings: find where set
print("crashes", tlib.crashes(), "alive", tlib.alive())
