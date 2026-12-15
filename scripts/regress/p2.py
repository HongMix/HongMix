import tlib, time, re
from tlib import api, rec
def st(): 
    x=tlib.state(); return int(re.search(r'<active>(\d+)',x).group(1)), int(re.search(r'<preview>(\d+)',x).group(1)), x
def chk(area,name,fn,expect_active,wait=0.3,**p):
    s,t=api(fn,**p); time.sleep(wait); a,pv,_=st()
    rec(area,name, s==200 and a==expect_active, f"{s} {t[:60]} active={a} preview={pv}")
A="Transitions"
api("PreviewInput", input="1")
chk(A,"Cut",'Cut',1)
api("PreviewInput", input="2"); chk(A,"Fade 500ms",'Fade',2,wait=1.0,duration="500")
api("PreviewInput", input="3"); chk(A,"Wipe 600ms",'Wipe',3,wait=1.2,duration="600")
api("PreviewInput", input="1"); chk(A,"Merge",'Merge',1,wait=1.5,duration="500")
chk(A,"Slide w/ input",'Slide',2,wait=1.2,input="2",duration="500")
chk(A,"Zoom",'Zoom',3,wait=1.2,input="3",duration="500")
chk(A,"CrossZoom",'CrossZoom',1,wait=1.2,input="1",duration="500")
chk(A,"Fly",'Fly',2,wait=1.2,input="2",duration="500")
chk(A,"CutDirect",'CutDirect',6,input="6")
chk(A,"Transition1 (AUTO)",'Transition1',2,wait=1.2,input="2")
# the four transition buttons as they were, put back after the Set* checks (only button 1 was restored before)
orig_tr = re.findall(r'<transition number="(\d)" effect="([^"]*)" duration="(\d+)"', tlib.state())
for k in (1,2,3,4):
    s,t=api("SetTransitionEffect%d"%k, value="Wipe"); rec(A,f"SetTransitionEffect{k}",s==200,t[:60])
    s,t=api("SetTransitionDuration%d"%k, value="700"); rec(A,f"SetTransitionDuration{k}",s==200,t[:60])
s,t=api("FadeToBlack"); time.sleep(1.2); x=tlib.state(); ftb = "<fadeToBlack>True" in x
rec(A,"FadeToBlack on", s==200 and ftb, t[:60]); api("FadeToBlack"); time.sleep(1.2); rec(A,"FadeToBlack off","<fadeToBlack>False" in tlib.state(),"")
s,t=api("SetFader", value="255"); time.sleep(.5); rec(A,"SetFader 255", s==200, t[:60])
# Stingers 1-4
S="Stinger"
for k in (1,2,3,4):
    api("PreviewInput", input=str(k%3+1))
    s,t=api("Stinger%d"%k); time.sleep(3.5); a,pv,_=st()
    rec(S,f"Stinger{k} (no media set)", s==200, f"{s} {t[:80]} active={a}")
for n, eff, dur in orig_tr:
    api("SetTransitionEffect%s"%n, value=eff); api("SetTransitionDuration%s"%n, value=dur)
time.sleep(0.5); now_tr = re.findall(r'<transition number="(\d)" effect="([^"]*)" duration="(\d+)"', tlib.state())
rec(A,"Transition buttons restored", len(orig_tr)==4 and now_tr==orig_tr, f"before={orig_tr} after={now_tr}")
s,t=api("SetStinger", input="5", value="500"); rec(S,"SetStinger media=ProRes alpha", s==200 and 'success' in t.lower(), t[:80])
api("PreviewInput", input="3"); s,t=api("Stinger1"); time.sleep(4); a,pv,_=st(); rec(S,"Stinger1 with media",s==200 and a==3,f"active={a} {t[:60]}")
# overlays
O="Overlays"
for k in (1,2,3,4,5,6,7,8):
    s,t=api(f"OverlayInput{k}In", input="4"); time.sleep(.6); x=tlib.state()
    on = re.search(rf'<overlay number="{k}"[^>]*>(\d+)</overlay>', x)
    rec(O,f"OverlayInput{k}In", s==200 and on is not None, f"{t[:50]} {on.group(0) if on else ''}")
    s,t=api(f"OverlayInput{k}Out"); time.sleep(.6)
api("OverlayInput1In", input="5"); time.sleep(.5)
s,t=api("OverlayInputAllOff"); time.sleep(.6); x=tlib.state()
rec(O,"OverlayInputAllOff", s==200 and not re.search(r'<overlay number="\d"[^/]*>\d+</overlay>',x), "")
# title
s,t=api("AddInput", value="Title|LowerThird"); rec("Inputs","AddInput Title|LowerThird", s==200 and 'success' in t.lower(), t[:80])
time.sleep(2); x=tlib.state()
tn = re.findall(r'number="(\d+)" type="(?:GT|Title|Xaml)[^"]*" title="([^"]*)"', x); print("titles", tn)
if tn:
    n=tn[-1][0]
    s,t=api("SetText", input=n, selectedIndex="0", value="회귀 시험 이름"); rec(O,"Title SetText", s==200 and 'success' in t.lower(), t[:80])
    s,t=api("OverlayInput2In", input=n); time.sleep(1); rec(O,"Title on overlay 2", s==200, t[:60]); api("OverlayInput2Out")
print("crashes", tlib.crashes(), "alive", tlib.alive())
