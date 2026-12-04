# Audio Unit plugins in the running app: lowpass on an input tone, bypass, limiter on Master, state saved.
import sys, time, json, os, urllib.request, urllib.parse, xml.etree.ElementTree as ET
S = sys.argv[1]; A = "http://127.0.0.1:8088/api/"; fails = 0
def api(fn, **kw):
    q = urllib.parse.urlencode(dict(Function=fn, **kw))
    try: return urllib.request.urlopen(A + "?" + q, timeout=15).read().decode()
    except urllib.error.HTTPError as e: return "ERR " + e.read().decode()
def state(): return ET.fromstring(urllib.request.urlopen(A, timeout=10).read())
def master():
    m = state().find("audio/master"); return float(m.get("meterF1")), float(m.get("meterF2"))
def level(secs=2.0):
    vals = []
    t = time.time()
    while time.time() - t < secs: vals.append(max(master())); time.sleep(0.1)
    return sum(vals) / len(vals)
def check(ok, msg):
    global fails; print(("ok   " if ok else "FAIL ") + msg); fails += 0 if ok else 1
print(api("AddInput", Value="Video|" + S + "/mlaudio/tone.mp4")); time.sleep(2)
api("SetInputLoop", Input="1", Value="on"); api("LoopOn", Input="1")
api("CutDirect", Input="1"); api("Play", Input="1"); time.sleep(2)
base = level(); print("tone level", round(base, 3))
check(base > 0.05, "tone reaches the master meter")
print(api("AudioPluginAdd", Input="1", Value="aufx:lpas:appl")); time.sleep(2)
r = api("AudioPluginParam", Input="1", Value="1,0,100"); print("param:", r); time.sleep(1.5)
low = level(); print("with lowpass 100 Hz", round(low, 3))
check(low < base * 0.35, "AULowpass at 100 Hz takes the tone down (%.3f → %.3f)" % (base, low))
api("AudioPluginBypass", Input="1", Value="1,on"); time.sleep(0.5)
byp = level(); print("bypassed", round(byp, 3))
check(byp > base * 0.8, "bypass brings it back")
api("AudioPluginBypass", Input="1", Value="1,off"); time.sleep(0.5)
print(api("AudioPluginAdd", Value="Master,AUPeakLimiter")); time.sleep(2)
lim = level(); check(lim > 0 and lim < base, "lowpass + limiter on Master still passes audio (%.3f)" % lim)
print(api("AudioPluginAdd", Input="1", Value="aufx:nope:none"))
check("not found" in api("AudioPluginAdd", Input="1", Value="aufx:nope:none"), "unknown plugin refused")
print(api("AudioPluginAdd", Input="1", Value="AUPeakLimiter")); time.sleep(2)
# a plugin leaves a chain that keeps another: bypassed first, then the swap (shared units render once per block)
api("AudioPluginRemove", Input="1", Value="1"); time.sleep(0.8)
back = level(); check(back > base * 0.5, "remove the lowpass from [lowpass, limiter]: tone back (%.3f)" % back)
api("AudioPluginRemove", Input="1", Value="1"); time.sleep(0.5)
check(level() > base * 0.5, "last plugin removed: tone still there")
print("FAILURES:", fails); sys.exit(1 if fails else 0)
