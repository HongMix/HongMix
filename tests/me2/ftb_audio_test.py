"""ME 1 / ME 2 / Master FTB on recorded audio. Needs a session whose output "Record" records Master as .mp4 and
"Record 2" records Bus A as .mov.   python3 tests/me2/ftb_audio_test.py <quiet tone clip> <louder tone clip>"""
import urllib.request, urllib.parse, time, sys, os, glob, subprocess, array, math, xml.etree.ElementTree as ET
import os, base64
# HONGMIX_API_PASSWORD: sent as Basic auth (the API asks for its password, also from this Mac)
if os.environ.get("HONGMIX_API_PASSWORD"):
    _o = urllib.request.build_opener(); _o.addheaders = [("Authorization", "Basic " + base64.b64encode((":" + os.environ["HONGMIX_API_PASSWORD"]).encode()).decode())]
    urllib.request.install_opener(_o)
A="http://127.0.0.1:8088/api/"; QUIET, LOUD = sys.argv[1], sys.argv[2]
def f(fn, **q):
    q["Function"]=fn
    try: return urllib.request.urlopen(A+"?"+urllib.parse.urlencode(q), timeout=15).read().decode()[:90]
    except urllib.error.HTTPError as e: return "ERR "+e.read().decode()[:120]
def st(): return ET.fromstring(urllib.request.urlopen(A, timeout=15).read())
before={i.get("number") for i in st().find("inputs")}
f("AddInput", Value="Video|"+QUIET); time.sleep(0.5); f("AddInput", Value="Video|"+LOUD); time.sleep(2)
hall, ad = [i.get("number") for i in st().find("inputs") if i.get("number") not in before]
for n in (hall, ad): f("LoopOn", Input=n); f("AudioAutoOn", Input=n)
f("SetInputDestination", Input=ad, Value="ME2")
f("CutDirect", Input=hall); f("ME2On"); f("SetME2AudioBus", Value="A"); f("PreviewInput", Input=ad); f("Cut"); time.sleep(1.5)
folder=os.path.expanduser("~/Movies/HongMix"); t0=time.time(); f("StartRecording"); marks=[]
def phase(name, secs): marks.append((name, time.time()-t0)); time.sleep(secs)
phase("both", 3)
f("FadeToBlack", Mix="1"); time.sleep(1.2); phase("me2ftb", 2.5); f("FadeToBlack", Mix="1"); time.sleep(1.2)
f("FadeToBlack"); time.sleep(1.2); phase("me1ftb", 2.5); f("FadeToBlack"); time.sleep(1.2)
f("MasterFadeToBlack"); time.sleep(1.2); phase("masterftb", 2.5); f("MasterFadeToBlack"); time.sleep(1.2)
phase("end", 1.5); f("StopRecording"); time.sleep(2.5)
files=sorted([p for p in glob.glob(folder+"/*") if os.path.getmtime(p)>t0])
def rms(path, start, dur):
    raw=subprocess.run(["ffmpeg","-loglevel","error","-ss",str(start),"-t",str(dur),"-i",path,"-ac","1","-ar","48000","-f","s16le","-"],capture_output=True).stdout
    a=array.array("h", raw); 
    return math.sqrt(sum(x*x for x in a)/max(1,len(a)))/32768 if a else -1
res={}
for p in files:
    ext=p.rsplit(".",1)[1]; label={"mp4":"Master (Record)","mov":"Bus A (Record 2)"}.get(ext, ext)
    res[label]={m: round(rms(p, t+0.6, 1.0),4) for m,t in marks if m!="end"}
    print(label, res[label])
for p in files: os.remove(p)
f("ME2Off"); f("RemoveInput", Input=ad); f("RemoveInput", Input=hall)
M=res.get("Master (Record)",{}); Ab=res.get("Bus A (Record 2)",{})
fails=0
def check(ok,n):
    global fails; print(("ok   " if ok else "FAIL ")+n); fails+=(not ok)
check(M["both"]>0.005 and Ab["both"]>1.5*M["both"], "start: Master hall tone, Bus A the louder commercial")
check(Ab["me2ftb"]<0.001 and abs(M["me2ftb"]/M["both"]-1)<0.2, "ME 2 FTB: Bus A silent, Master unchanged")
check(M["me1ftb"]<0.001 and abs(Ab["me1ftb"]/Ab["both"]-1)<0.2, "ME 1 FTB: Master silent, Bus A unchanged")
check(M["masterftb"]<0.001 and Ab["masterftb"]<0.001, "Master FTB: both silent")
print("FAILURES:", fails)
