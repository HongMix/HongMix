import tlib, time, re, os
from tlib import api, rec, REG, MEDIA
def ov(x): return re.findall(r'<overlay number="(\d)"[^>]*>(\d+)</overlay>', x)
TD="TitleDesk (2.9.6)"
api("AddInput", value="Title|LowerThird"); time.sleep(1.5)
s,t=api("OpenWindow", value="titledesk"); time.sleep(2); rec(TD,"OpenWindow titledesk", s==200 and any(w['name'] in ('H 타이틀 데스크','H Title Desk') for w in tlib.windows()), [w['name'] for w in tlib.windows()])
for fn,v in [("TitleDeskSelect","1"),("TitleDeskTake",None),("TitleDeskUpdate",None),("TitleDeskOut",None),("TitleDeskNext",None),("TitleDeskTake",None),("TitleDeskPrevious",None),("TitleDeskNextRow",None),("TitleDeskPreviousRow",None),("TitleDeskToggle","1"),("TitleDeskToggle","1"),("TitleDeskTake","2"),("TitleDeskAllOut",None)]:
    s,t=api(fn,value=v) if v else api(fn); time.sleep(1.0); x=tlib.state()
    rec(TD,f"{fn} {v or ''}", s==200, f"{s} {t[:70]} overlays={ov(x)}")
x=tlib.state(); rec(TD,"AllOut leaves no overlay", not ov(x), ov(x))
s,t=api("CloseWindow", value="titledesk"); rec(TD,"CloseWindow titledesk", s==200 and 'success' in t.lower(), t[:60])
# CCU
C="CCU (2.9.6)"
s,t=api("OpenWindow", value="ccu"); time.sleep(2.5); ws=[w['name'] for w in tlib.windows()]
rec(C,"OpenWindow ccu (no camera)", s==200 and 'Camera Control' in ws, ws)
s,t=api("CloseWindow", value="ccu"); time.sleep(1); rec(C,"CloseWindow ccu", s==200 and 'Camera Control' not in [w['name'] for w in tlib.windows()], t[:60])
# Audio Player
AP="AudioPlayer (2.9.6)"
s,t=api("AddInput", value="AudioPlayer|"); rec(AP,"AddInput AudioPlayer", s==200 and 'success' in t.lower(), t[:60])
time.sleep(1)
for f in ("20_tone_1k_48k_stereo.wav","21_tone_440_44k_stereo.mp3","22_tone_250_48k_stereo.m4a"):
    s,t=api("AudioPlayerAdd", value=f"{MEDIA}/{f}"); rec(AP,"AudioPlayerAdd "+f, s==200 and 'success' in t.lower(), t[:60])
x=tlib.state(); apn=re.search(r'number="(\d+)" type="[^"]*" title="Audio Player"',x); apn=apn.group(1) if apn else None
print("AP input", apn)
if apn: api("SetVolume", input=apn, value="80"); api("AudioOn", input=apn)
def apmeter():
    x=tlib.state(); m=re.search(rf'number="{apn}"[^>]*meterF1="([\d.]+)"',x); return float(m.group(1)) if m else -1
s,t=api("AudioPlayerPlay", value="1"); time.sleep(3); m1=apmeter(); rec(AP,"AudioPlayerPlay 1 -> meter", s==200 and m1>0.001, f"meter={m1} {t[:60]}")
s,t=api("AudioPlayerNext"); time.sleep(1); m2=apmeter(); time.sleep(3); m3=apmeter(); rec(AP,"AudioPlayerNext (crossfade) keeps sound", s==200 and m2>0.001 and m3>0.001, f"during={m2} after={m3}")
s,t=api("AudioPlayerPrevious"); time.sleep(2); rec(AP,"AudioPlayerPrevious", s==200, t[:60])
s,t=api("AudioPlayerPause"); q,m=tlib.wait_silent(apmeter, 0.001, 3.0); rec(AP,"AudioPlayerPause -> silent", s==200 and q, f"meter={m}")
s,t=api("AudioPlayerPlayPause"); time.sleep(2); m=apmeter(); rec(AP,"AudioPlayerPlayPause resumes", s==200 and m>0.001, f"meter={m}")
s,t=api("AudioPlayerStop"); q,m=tlib.wait_silent(apmeter, 0.001, 3.0); rec(AP,"AudioPlayerStop -> silent", s==200 and q, f"meter={m}")
s,t=api("OpenWindow", value="audioplayer"); time.sleep(2); rec(AP,"OpenWindow audioplayer", s==200 and 'Audio Player' in [w['name'] for w in tlib.windows()], "")
api("CloseWindow", value="audioplayer")
# NDI reconnect
N="NDI"
x=tlib.state(); n=re.search(r'number="(\d+)" type="NDI"',x).group(1)
s,t=api("NDIReconnect", input=n); time.sleep(6); x=tlib.state(); f=re.search(rf'<inputStats number="{n}"[^>]*measuredFps="([\d.]+)"[^>]*status="([^"]*)"',x)
rec(N,"NDIReconnect (2.9.6) -> frames again", s==200 and f and float(f.group(1))>20, f"{t[:50]} {f.groups() if f else None}")
# AR follow
AR="AR follow (2.9.6)"
x=tlib.state(); tt=re.findall(r'number="(\d+)" type="(?:GT|Title)"',x)
# ARFollowAuto answers at once and searches in the background; "nothing" (no subject in the picture) is a pass:
# the call worked, the video simply has no face. The result shows as inputs[].arFollowAuto in /api/state.
def arauto():
    try: return next((i.get("arFollowAuto","") for i in tlib.jstate().get("inputs",[]) if str(i.get("number"))==tt[0]), "")
    except Exception: return ""
s,t=api("ARFollowAuto", input=tt[0], value="2")
q,res=tlib.poll(arauto, lambda v: v in ("found","nothing"), 6.0, 0.25)
nosubj = s!=200 and ("No picture" in t or "찾은 것이 없" in t or "nothing" in t.lower())
rec(AR,"ARFollowAuto on video input (found or no subject)", (s==200 and q) or nosubj, f"{s} {t[:60]} result={res}")
s,t=api("ARFollow", input=tt[0], value="2,0.4,0.3,0.2,0.4"); time.sleep(3); rec(AR,"ARFollow box", s==200, f"{s} {t[:80]}")
# ARFollowPosition works only on a graphic that follows: after ARFollow (an ARFollowAuto with "nothing" leaves none)
s,t=api("ARFollowPosition", input=tt[0], value="Below,0.05"); rec(AR,"ARFollowPosition", s==200, f"{s} {t[:80]}")
s,t=api("ARFollowStop", input=tt[0]); rec(AR,"ARFollowStop input", s==200, f"{s} {t[:80]}")
s,t=api("ARFollowStop"); rec(AR,"ARFollowStop all", s==200, f"{s} {t[:80]}")
print("crashes", tlib.crashes(), "alive", tlib.alive())
