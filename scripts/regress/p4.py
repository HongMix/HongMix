import tlib, time, re, subprocess, os, glob, json
from tlib import api, rec, REG
P="Replay"
s,t=api("SnapshotView", value=f"replaytest,{REG}/replay"); print("replaytest", s, t[:100])
s,t=api("ReplaySetSource", input="2", value="1"); rec(P,"ReplaySetSource CAM1=input2", s==200 and 'success' in t.lower(), t[:80])
api("ReplaySetSource", input="3", value="2")
s,t=api("ReplayStartRecording"); time.sleep(3); x=tlib.state()
rec(P,"ReplayStartRecording", s==200 and 'recording="True"' in re.search(r'<hmReplay[^>]*>',x).group(0), re.search(r'<hmReplay[^>]*>',x).group(0))
time.sleep(10)
s,t=api("ReplayMarkIn"); rec(P,"ReplayMarkIn", s==200 and 'success' in t.lower(), t[:60])
time.sleep(4)
s,t=api("ReplayMarkOut"); time.sleep(1); x=tlib.state(); ev=re.search(r'<hmReplay[^>]*>',x).group(0)
rec(P,"ReplayMarkOut -> event", s==200 and 'events="1"' in ev, ev)
s,t=api("ReplayMarkInOut", value="4"); time.sleep(1); ev=re.search(r'<hmReplay[^>]*>',tlib.state()).group(0); rec(P,"ReplayMarkInOut 4s", s==200 and 'events="2"' in ev, ev)
s,t=api("ReplaySetSpeed", value="0.5"); rec(P,"ReplaySetSpeed 0.5", s==200 and 'success' in t.lower(), t[:60])
ra=tlib.ensure_replay_inputs(); rec(P,"Precondition: Replay A input (AddInput Replay|A)", ra is not None, f"Replay A = input {ra}")
s,t=api("ReplayPlayLastEventToOutput"); time.sleep(3); x=tlib.state()
act=int(re.search(r'<active>(\d+)',x).group(1)); ttl=re.search(rf'number="{act}" type="([^"]*)" title="([^"]*)"',x)
rec(P,"ReplayPlayLastEventToOutput (slow-mo on Program)", s==200 and ttl and 'eplay' in (ttl.group(1)+ttl.group(2)), f"active={act} {ttl.groups() if ttl else None} {t[:60]}")
time.sleep(6)
api("CutDirect", input="2"); time.sleep(1)
for fn in ("ReplayPlay","ReplayPause","ReplayLive","ReplayRecorded","ReplayPlayEvent","ReplayJumpFrames","ReplayJumpSeconds","ReplayFastForward","ReplayFastBackward","ReplayForward","ReplayReverse","ReplaySelectChannelA","ReplaySelectChannelB","ReplaySelectChannelAB","ReplayCamera2","ReplayACamera1","ReplayBCamera2","ReplayChangeSpeed"):
    v={"ReplayPlayEvent":"1","ReplayJumpFrames":"-5","ReplayJumpSeconds":"-1","ReplayChangeSpeed":"0.1"}.get(fn)
    s,t=api(fn, value=v) if v else api(fn); rec(P,fn, s==200, f"{s} {t[:60]}"); time.sleep(.4)
before=set(glob.glob(REG+"/**/*", recursive=True))
s,t=api("ReplayExportLastEvent", value="horizontal"); rec(P,"ReplayExportLastEvent call", s==200 and 'success' in t.lower(), t[:80])
for _ in range(40):
    time.sleep(1.5); ev=re.search(r'<hmReplay[^>]*>',tlib.state()).group(0)
    if 'exporting="0"' in ev: break
new=[f for f in set(glob.glob(REG+"/**/*", recursive=True))-before if os.path.isfile(f)]
new+= [f for f in glob.glob(os.path.join(os.environ.get("HONGMIX_FAKE_HOME") or os.path.expanduser("~"), "Movies/HongMix*/**/*"),recursive=True) if os.path.getmtime(f)>time.time()-120]
print("new files", new)
vids=[f for f in new if f.lower().endswith((".mp4",".mov"))]
if vids:
    f=vids[0]; pr=subprocess.run(["ffprobe","-v","error","-show_entries","stream=codec_type,codec_name:format=duration","-of","json",f],capture_output=True,text=True).stdout
    rec(P,"Exported clip probes", '"video"' in pr, f"{f} {pr.replace(chr(10),'')[:200]}")
else:
    rec(P,"Exported clip found", False, "no new file; "+ev)
s,t=api("ReplayStopRecording"); time.sleep(2); rec(P,"ReplayStopRecording", s==200,t[:60])
print("crashes", tlib.crashes(), "alive", tlib.alive())
