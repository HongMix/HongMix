import tlib, time, re
from tlib import api, ok, rec, MEDIA
A="Inputs"
def add(v, name):
    s,t=api("AddInput", value=v); g = s==200 and "success" in t.lower()
    rec(A, "AddInput "+name, g, f"{s} {t[:120]}")
    return g
add("Colour|#3366CC","Colour")
add(f"Video|{MEDIA}/01_h264_1080p2997_stereo48k.mp4","Video 1080p29.97 stereo")
add(f"Video|{MEDIA}/04_h264_1080p50_bars.mp4","Video bars")
add(f"Image|{MEDIA}/31_png_alpha_corner_logo.png","Image PNG alpha")
add(f"Video|{MEDIA}/08_prores4444_alpha_lowerthird.mov","ProRes alpha LT")
add("TestSignal|","TestSignal")
add("Browser|http://127.0.0.1:8767/page.html","Browser local page")
add(f"Video|{MEDIA}/20_tone_1k_48k_stereo.wav","Audio file WAV")
add("Title|","Title (default)")
add("Clock|","Clock")
time.sleep(4)
for n in ("01_h264_1080p2997_stereo48k.mp4","04_h264_1080p50_bars.mp4","08_prores4444_alpha_lowerthird.mov","20_tone_1k_48k_stereo.wav"):
    api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
s,t=api("StartExternal"); rec("Outputs","StartExternal (NDI out)", s==200 and "success" in t.lower(), t[:100])
time.sleep(3)
found = tlib.hs.ndi_find(["HongMix Regress"], wait_s=12)
rec(A, "NDI own output discovered", bool(found), found)
if found:
    add("NDI|"+found["HongMix Regress"], "NDI (own output)")
time.sleep(6)
x = tlib.state()
inputs = re.findall(r'<input key="[^"]*" number="(\d+)" type="([^"]*)" title="([^"]*)"[^>]*state="([^"]*)"', x)
for i in inputs: print(i)
open(tlib.T+"/state1.xml","w").write(x)
print("crashes", tlib.crashes(), "alive", tlib.alive())
