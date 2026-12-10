import urllib.request, urllib.parse, time, sys, json, xml.etree.ElementTree as ET
import os, base64
# HONGMIX_API_PASSWORD: sent as Basic auth (the API asks for its password, also from this Mac)
if os.environ.get("HONGMIX_API_PASSWORD"):
    _o = urllib.request.build_opener(); _o.addheaders = [("Authorization", "Basic " + base64.b64encode((":" + os.environ["HONGMIX_API_PASSWORD"]).encode()).decode())]
    urllib.request.install_opener(_o)
A="http://127.0.0.1:8088/api/"; S=sys.argv[1]; phase=sys.argv[2]
def f(fn, **q):
    q["Function"]=fn
    try: return urllib.request.urlopen(A+"?"+urllib.parse.urlencode(q), timeout=15).read().decode()[:80]
    except urllib.error.HTTPError as e: return "ERR "+e.read().decode()[:120]
def st(): return ET.fromstring(urllib.request.urlopen(A, timeout=15).read())
if phase=="setup":
    n=len(list(st().find("inputs")))
    f("AddInput", Value="Colour|#00FF00"); f("AddInput", Value="Colour|#FF0000"); time.sleep(1)
    green,red=str(n+1),str(n+2)
    f("ME2On"); f("SetMEName", Value="2,Stream"); f("SetME2Transition", Value="Wipe,800")
    f("ActiveInput", Input=green, Mix="1"); f("PreviewInput", Input=red, Mix="1")
    f("MasterOverlay1In", Input=red); time.sleep(0.6); f("OverlayInput2In", Input=green, Mix="1"); time.sleep(0.6)
    json.dump({"green":green,"red":red}, open(S+"/t3.json","w"))
    print("set up; waiting for autosave"); time.sleep(6)
else:
    ids=json.load(open(S+"/t3.json")); s=st(); fails=0
    def check(ok,name):
        global fails; print(("ok   " if ok else "FAIL ")+name); fails+= (not ok)
    m=s.find("mix"); h=s.find("hmME"); ms=s.find("hmMaster")
    check(m is not None, "ME 2 is back after restart")
    check(m is not None and m.findtext("active")==ids["green"] and m.findtext("preview")==ids["red"], "ME 2 Program/Preview restored")
    check(h is not None and h.get("name")=="Stream" and h.get("effect")=="Wipe" and h.get("duration")=="800", "ME 2 name and transition restored")
    check(h is not None and all(o.text is None for o in h), "ME 2 overlays start off")
    check(ms.find("overlay").text is None and ms.get("fadeToBlack")=="False", "Master Overlay starts off")
    f("MasterOverlay1In"); time.sleep(0.5)
    check(st().find("hmMaster/overlay").text==ids["red"], "Master Overlay 1 remembers its input")
    f("MasterOverlay1Out"); f("ME2Off"); f("RemoveInput", Input=ids["red"]); f("RemoveInput", Input=ids["green"])
    print("FAILURES:", fails)
