import urllib.request, urllib.parse, time, sys, os, glob, subprocess, xml.etree.ElementTree as ET
import os, base64
# HONGMIX_API_PASSWORD: sent as Basic auth (the API asks for its password, also from this Mac)
if os.environ.get("HONGMIX_API_PASSWORD"):
    _o = urllib.request.build_opener(); _o.addheaders = [("Authorization", "Basic " + base64.b64encode((":" + os.environ["HONGMIX_API_PASSWORD"]).encode()).decode())]
    urllib.request.install_opener(_o)
A="http://127.0.0.1:8088/api/"; S=sys.argv[1]
fails=0
def f(fn, **q):
    q["Function"]=fn
    try: return urllib.request.urlopen(A+"?"+urllib.parse.urlencode(q), timeout=15).read().decode()[:90]
    except urllib.error.HTTPError as e: return "ERR "+e.read().decode()[:120]
def st(): return ET.fromstring(urllib.request.urlopen(A, timeout=15).read())
def check(ok, name):
    global fails
    print(("ok   " if ok else "FAIL ")+name)
    if not ok: fails+=1
def near(px, rgb, tol=40): return all(abs(a-b)<=tol for a,b in zip(px,rgb))
folder=os.path.expanduser("~/Movies/HongMix"); made=[]
def centre_rec():
    t0=time.time(); f("StartRecording"); time.sleep(2.5); f("StopRecording"); time.sleep(2)
    files=sorted([p for p in glob.glob(folder+"/*") if os.path.getmtime(p)>t0], key=os.path.getmtime); made.extend(files)
    pxs=[]
    for p in files:
        subprocess.run(["ffmpeg","-loglevel","error","-y","-ss","1.2","-i",p,"-frames:v","1","-vf","scale=8:8",S+"/rec.ppm"])
        pxs.append(tuple(open(S+"/rec.ppm","rb").read()[-3:]))
    if len(set(pxs))>1 and not all(near(a,pxs[0]) for a in pxs): print("  recordings differ:", pxs)
    return pxs[0] if all(near(a,pxs[0]) for a in pxs) else (-999,-999,-999)
def centre_pgm():
    f("Snapshot", Value=S+"/pgm.png"); time.sleep(0.5)
    subprocess.run(["sips","-s","format","bmp","-z","8","8",S+"/pgm.png","--out",S+"/pgm.bmp"],capture_output=True)
    d=open(S+"/pgm.bmp","rb").read(); off=int.from_bytes(d[10:14],"little")
    # bottom-up rows, BGR(A); take row 4 col 4
    bpp=int.from_bytes(d[28:30],"little")//8; row=((8*bpp+3)//4)*4
    p=d[off+4*row+4*bpp: off+4*row+4*bpp+3]; return (p[2],p[1],p[0])
BLUE,RED,GREEN,YEL,BLACK=(0,0,255),(255,0,0),(0,255,0),(255,255,0),(0,0,0)
before={i.get("number") for i in st().find("inputs")}
for c in ["#0000FF","#FF0000","#00FF00","#FFFF00"]: f("AddInput", Value="Colour|"+c); time.sleep(0.4)
time.sleep(1)
blue,red,green,yel=[i.get("number") for i in st().find("inputs") if i.get("number") not in before]
recs=[o.attrib["name"] for o in st().iter("output") if o.get("kind")=="record"]; print("record outputs:", recs)

check(f("CutDirect", Input=green, Mix="1").startswith("ERR ME 2 is off"), "Mix=1 while ME 2 is off is refused")
check(st().find("mix") is None, "no <mix> block while ME 2 is off")
f("CutDirect", Input=blue); f("PreviewInput", Input=red); time.sleep(0.3)
f("ME2On"); time.sleep(0.3)
m=st().find("mix")
check(m is not None and m.findtext("active")==blue and m.findtext("preview")==red, "ME2On starts with ME 1's Program/Preview")
check(f("ActiveInput", Input=green, Mix="1").startswith("Function completed"), "ActiveInput Mix=1 accepted")
time.sleep(0.4)
s=st(); check(s.find("mix").findtext("active")==green and s.findtext("active")==blue, "ME 2 shows green, ME 1 still blue")
for rec in recs: f("SetOutputSource", Value=rec+",ME2")
check(all(o.get("source")=="ME2" for o in st().iter("output") if o.get("name") in recs), "output sources read ME2")
px=centre_rec(); print("  ME 2 rec", px); check(near(px,GREEN), "recording of ME 2 is green")
px=centre_pgm(); print("  pgm", px); check(near(px,BLUE), "Program (ME 1) is blue")

f("MasterOverlay1In", Input=red); time.sleep(1.0)
s=st(); check(s.find("hmMaster/overlay").text==red, "XML shows Master Overlay 1")
px=centre_rec(); print("  ME 2 rec", px); check(near(px,RED), "Master Overlay on ME 2")
px=centre_pgm(); print("  pgm", px); check(near(px,RED), "Master Overlay on ME 1")
f("MasterFadeToBlack"); time.sleep(1.4)
px=centre_rec(); print("  ME 2 rec", px); check(near(px,BLACK,20), "Master FTB: ME 2 black")
px=centre_pgm(); print("  pgm", px); check(near(px,BLACK,20), "Master FTB: ME 1 black")
check(st().find("hmMaster").get("fadeToBlack")=="True", "XML Master fadeToBlack True")
f("MasterFadeToBlack"); f("MasterOverlay1Out"); time.sleep(1.4)

f("OverlayInput1In", Input=yel, Mix="1"); time.sleep(1.0)
px=centre_rec(); print("  ME 2 rec", px); check(near(px,YEL), "ME 2 overlay 1 is on ME 2")
px=centre_pgm(); print("  pgm", px); check(near(px,BLUE), "ME 2 overlay leaves ME 1 alone")
s=st(); check([o for o in s.find("overlays")][0].text is None, "ME 1 overlay 1 stays off")
f("OverlayInput1Out", Mix="1"); time.sleep(0.8)

f("PreviewInput", Input=blue, Mix="1"); f("Fade", Duration="600", Mix="1"); time.sleep(0.25)
check(st().find("hmME").get("transitioning")=="True", "ME 2 fade running")
time.sleep(1.0)
m=st().find("mix"); check(m.findtext("active")==blue and m.findtext("preview")==green, "ME 2 fade swaps Program/Preview")
check(st().find("hmME").get("transitioning")=="False", "ME 2 fade finished")
f("OverlayInput2In", Input=yel, Mix="0,1"); time.sleep(0.8)
s=st(); check([o for o in s.find("overlays")][1].text==yel and s.find("hmME/overlay[@number='2']").text==yel, "Mix=0,1 puts an overlay on both MEs")
f("OverlayInput2Out", Mix="0,1"); time.sleep(0.8)
check(f("Stinger2", Mix="1").startswith("ERR ME 2 has Stinger1 only"), "Stinger2 with Mix=1 refused (ME 2 has Stinger1; see stinger_test.py)")
check(f("Cut", Mix="2").startswith("ERR Mix 2 not available"), "Mix=2 refused")
check(f("OverlayInput5In", Input=yel, Mix="1").startswith("ERR ME 2 has overlays 1"), "ME 2 overlay 5 refused")
check(f("SetMEName", Value="2,Stream").startswith("Function"), "SetMEName")
check(st().find("hmME").get("name")=="Stream", "XML shows ME 2 name")
f("Cut"); time.sleep(0.3)
check(st().findtext("active")==red, "plain Cut still switches ME 1")
# Companion's Transition action sends Transition1-4 (ME 1's buttons) with Mix
f("PreviewInput", Input=green, Mix="1"); f("Transition1", Mix="1"); time.sleep(0.2)
check(st().find("hmME").get("transitioning")=="True", "Transition1 Mix=1 runs on ME 2")
d1=int(st().find("transitions/transition[@number='1']").get("duration"))/1000
time.sleep(d1+0.6); check(st().find("mix").findtext("active")==green, "Transition1 Mix=1 finished on ME 2 (button 1: %.1f s)"%d1)
# a removed input disappears from ME 2 and the Master Overlays
f("AddInput", Value="Colour|#FF00FF"); time.sleep(1)
tmp=[i.get("number") for i in st().find("inputs")][-1]
f("ActiveInput", Input=tmp, Mix="1"); f("MasterOverlay2In", Input=tmp); time.sleep(0.6)
f("MasterOverlay2Out"); time.sleep(0.6); f("RemoveInput", Input=tmp); time.sleep(0.8)
s2=st(); check(s2.find("mix").findtext("active")=="0", "removed input: ME 2 Program empty")
check(f("MasterOverlay2In").startswith("ERR Input not found"), "removed input: Master Overlay 2 can't bring it back")
for rec in recs: f("SetOutputSource", Value=rec+",Output")
f("ME2Off"); time.sleep(0.3)
check(st().find("mix") is None and st().find("hmME") is None, "ME2Off removes ME 2")
for p in made: os.remove(p)
print("removed", len(made), "test recordings")
print("FAILURES:", fails)
