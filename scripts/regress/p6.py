import tlib, time, re
from tlib import api, rec
AU="Audio"
def m(tag): return tlib.meter(tag)
x=tlib.state()
nums=re.findall(r'<input key="[^"]*" number="(\d+)"',x)
for n in nums:
    if n!="2": api("AudioOff", input=n)
api("AudioOn", input="2"); api("AudioAutoOff", input="2"); api("SetVolume", input="2", value="100"); time.sleep(2)
mm=m("master"); rec(AU,"Master meter with input 2 on", mm>0.01, mm)
s,t=api("AudioOff", input="2"); q,mm2=tlib.wait_silent(lambda: m("master")); rec(AU,"AudioOff input -> Master silent", s==200 and q, mm2)
api("AudioOn", input="2"); time.sleep(1.5)
s,t=api("SetVolume", input="2", value="30"); time.sleep(1.5); mm3=m("master"); rec(AU,"SetVolume 30 lowers Master", s==200 and 0<mm3<mm, f"{mm3} vs {mm}")
api("SetVolume", input="2", value="100")
s,t=api("MasterAudioOff"); q,b=tlib.wait_bus("master",'muted="True"'); rec(AU,"MasterAudioOff", s==200 and q, b)
s,t=api("MasterAudioOn"); q,b=tlib.wait_bus("master",'muted="False"'); rec(AU,"MasterAudioOn", s==200 and q, t[:50])
# buses
s,t=api("AudioBusOn", input="2", value="A"); time.sleep(1.5); a=m("busA"); rec(AU,"AudioBusOn A -> Bus A meter", s==200 and a>0.01, a)
s,t=api("BusAAudioOff"); q,b=tlib.wait_bus("busA",'muted="True"'); a2=m("busA"); rec(AU,"BusAAudioOff mutes Bus A", s==200 and q, f"meter={a2}")
mmB=m("master"); rec(AU,"Bus A mute leaves Master", mmB>0.01, mmB)
api("BusAAudioOn"); tlib.wait_bus("busA",'muted="False"')
s,t=api("BusXSendToMasterOn", value="A"); q,b=tlib.wait_bus("busA",'sendToMaster="True"'); rec(AU,"BusXSendToMasterOn A", s==200 and q, t[:50]); api("BusXSendToMasterOff", value="A"); tlib.wait_bus("busA",'sendToMaster="False"')
s,t=api("BusXSoloOn", value="A"); q,b=tlib.wait_bus("busA",'solo="True"'); rec(AU,"BusXSoloOn A", s==200 and q, t[:50]); api("BusXSoloOff", value="A"); tlib.wait_bus("busA",'solo="False"')
s,t=api("AudioBusOff", input="2", value="A"); q,a3=tlib.wait_silent(lambda: m("busA")); rec(AU,"AudioBusOff A -> Bus A silent", s==200 and q, a3)
s,t=api("SetMasterVolume", value="50"); rec(AU,"SetMasterVolume 50", s==200, t[:50]); api("SetMasterVolume", value="100")
# MultiView
MV="MultiView"
s,t=api("OpenWindow", value="multiview"); time.sleep(2.5); ws=[w['name'] for w in tlib.windows()]
rec(MV,"OpenWindow multiview", s==200 and any('MultiView' in w for w in ws), ws)
s,t=api("SetOutput3", value="MultiView"); rec(MV,"SetOutput3 MultiView", s==200 and 'success' in t.lower(), t[:50])
api("CloseWindow", value="multiview")
# the audio mixer module may already be open (saved layout): close it first, and "Already open" still counts as ok
api("ModuleClose", value="audioMixer"); time.sleep(0.5)
s,t=api("ModuleAdd", value="audioMixer"); rec(AU,"ModuleAdd audioMixer", s==200 or "Already open" in t, f"{s} {t[:50]}")
print("crashes", tlib.crashes(), "alive", tlib.alive())
