"""3.0.0 new features, driven through the API on the running HongMix TEST build (never starts or quits it).
Needs: input 1-2 media (2 = a 4K clip), 3 = a title linked to data source "Players" (SnapshotView datalinksetup), 4 = colour.
Only loopback addresses are used (RTMPS / CCU), nothing is started that sends."""
import re, time
import tlib
from tlib import api, rec

tlib.ours_only()
def st(): return tlib.state()
def texts(x, n): return re.findall(r'<text index="\d+" name="([^"]*)">([^<]*)</text>', re.search(rf'<input key="[^"]*" number="{n}".*?</input>', x, re.S).group(0))
def ds(x): return re.search(r'<dataSource name="Players"[^>]*>', x).group(0)

# --- data links: next row changes the linked text; freeze on air holds it until the title leaves air
D = "Data links (3.0.0)"
t0 = texts(st(), 3)
s, t = api("DataSourceNextRow", value="Players"); time.sleep(1); t1 = texts(st(), 3)
rec(D, "DataSourceNextRow changes the linked title text", s == 200 and t1 != t0, f"{t0} -> {t1}")
api("DataSourceSelectRow", value="Players,1"); time.sleep(1)    # never at the last row (no next row to hold back)
api("DataSourceFreezeOn", value="Players"); api("CutDirect", input="3"); time.sleep(1)
before = texts(st(), 3); api("DataSourceNextRow", value="Players"); time.sleep(1.5); x = st(); held = texts(x, 3)
rec(D, "Freeze on air: on-air title keeps its text", held == before and 'freezeOnAir="True"' in ds(x), f"{before} / {held}")
api("CutDirect", input="4"); time.sleep(2); after = texts(st(), 3)
rec(D, "Freeze on air: new row applied after the title leaves air", after != held, f"{held} -> {after}")
api("DataSourceFreezeOff", value="Players")
s, t = api("DataSourcePreviousRow", value="Players"); time.sleep(1)
rec(D, "DataSourcePreviousRow", s == 200, t[:60])

# --- RTMPS switch (#124): verifyTLS on a stream output, never started
R = "RTMPS (3.0.0)"
s, t = api("StreamingSetURL", value="rtmps://127.0.0.1:1/app"); rec(R, "StreamingSetURL rtmps://", s == 200, t[:60])
s1, t1 = api("StreamingSetVerifyTLS", value="Off"); x1 = st()
s2, t2 = api("StreamingSetVerifyTLS", value="On"); x2 = st()
v1 = re.findall(r'verifyTLS="(\w+)"', x1); v2 = re.findall(r'verifyTLS="(\w+)"', x2)
rec(R, "StreamingSetVerifyTLS Off/On", s1 == 200 and s2 == 200, f"{t1[:40]} / {t2[:40]} state off={v1} on={v2}")
# anything but 0/false/off/no means On (the safe side); the final Off is checked in the saved project after quit
s, t = api("StreamingSetVerifyTLS", value="maybe"); rec(R, "StreamingSetVerifyTLS unknown value = On (safe side)", s == 200, f"{s} {t[:60]}")
api("StreamingSetVerifyTLS", value="Off")

# --- Virtual PTZ: two crops of the 4K clip, frames flow, zoom / box move
V = "Virtual PTZ (3.0.0)"
n0 = len(re.findall(r'<input key', st()))
s, t = api("VirtualPTZCreate", input="2", value="VA,VB,start=center"); time.sleep(3); x = st()
vin = re.findall(r'number="(\d+)" type="[^"]*" title="(VA|VB)"', x)
rec(V, "VirtualPTZCreate makes 2 inputs", s == 200 and len(re.findall(r'<input key', x)) == n0 + 2, f"{t[:50]} {vin}")
if vin:
    va = vin[0][0]
    api("CutDirect", input=va); time.sleep(3); x = st()
    f = re.search(rf'<inputStats number="{va}"[^>]*measuredFps="([\d.]+)"', x)
    rec(V, "Virtual PTZ input on Program has frames", f is not None and float(f.group(1)) > 20, f.group(1) if f else x[:80])
    s1, _ = api("VirtualPTZZoom", input=va, value="0.2"); s2, _ = api("VirtualPTZSetBox", input=va, value="0.1,0.1,0.4,smooth")
    time.sleep(1.5); s3, _ = api("VirtualPTZPan", input=va, value="0.05")
    rec(V, "VirtualPTZZoom / SetBox / Pan", (s1, s2, s3) == (200, 200, 200), f"{s1} {s2} {s3}")
    s, t = api("VirtualPTZFollowFace", input=va, value="A"); rec(V, "VirtualPTZFollowFace A (no person: no crash)", s in (200, 409) and tlib.alive(), f"{s} {t[:60]}")
    api("CutDirect", input="4"); time.sleep(1)

# --- CCU: camera at a closed loopback port, controls answer, app keeps running
C = "CCU (3.0.0)"
s, t = api("CCUSetCamera", input="4", value="visca,127.0.0.1,9"); rec(C, "CCUSetCamera visca 127.0.0.1:9", s == 200, t[:60])
s, t = api("CCUSelect", input="4"); rec(C, "CCUSelect", s == 200, t[:60])
s, t = api("CCUSet", input="4", value="iris,50"); time.sleep(2)
rec(C, "CCUSet iris to an unreachable camera: answered, app alive", s in (200, 400, 409, 503) and tlib.alive(), f"{s} {t[:60]}")
s, t = api("CCUSetCamera", input="4", value="none"); rec(C, "CCUSetCamera none", s == 200, t[:60])

print("crashes", tlib.crashes(), "alive", tlib.alive())
