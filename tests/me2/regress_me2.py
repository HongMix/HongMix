"""2.9.6 ME 2 functional regression cases (part of the release's item-by-item function test).
Runs against an already running HongMix test build on 127.0.0.1:8088; it never starts or quits the app.

  python3 tests/me2/regress_me2.py            # prints PASS/FAIL lines, exit 1 on any FAIL

Covers: ME 2 off by default and the off-guard ("ME 2 off" for every ME 2 / Master command, nothing changes),
ME2On / ME2Off / ME2OnOff, Mix=1 on PreviewInput / Cut / Fade / CutDirect / OverlayInputN / FadeToBlack,
CutBoth, ME2Follow / ME2Own, Master overlay + Master FTB, tally (me2Tally per input, Master overlay counts on
ME 1 too), the off-refusal while an output shows ME 2 (Value=Force), and clean-up (ME 2 off at the end).
Adds three colour inputs and removes them again.
"""
import json, sys, time, urllib.error, urllib.parse, urllib.request, os, base64

API = "http://127.0.0.1:8088/api/"
if os.environ.get("HONGMIX_API_PASSWORD"):
    _o = urllib.request.build_opener()
    _o.addheaders = [("Authorization", "Basic " + base64.b64encode((":" + os.environ["HONGMIX_API_PASSWORD"]).encode()).decode())]
    urllib.request.install_opener(_o)
fails = 0


def f(fn, **q):
    q = {k[0].upper() + k[1:]: v for k, v in q.items()}
    q["Function"] = fn
    try:
        return urllib.request.urlopen(API + "?" + urllib.parse.urlencode(q), timeout=15).read().decode()[:160]
    except urllib.error.HTTPError as e:
        return "ERR " + e.read().decode()[:160]


def state():
    return json.loads(urllib.request.urlopen(API + "state", timeout=15).read())


def rec(name, ok, detail=""):
    global fails
    print(("PASS " if ok else "FAIL ") + "ME 2 / " + name + (" : " + str(detail)[:160] if detail else ""), flush=True)
    if not ok:
        fails += 1


def ok(r):
    return r.startswith("Function completed")


def num(s, n):
    return next(i for i in s["inputs"] if i["number"] == n)


s0 = state()
if s0.get("me2", {}).get("on"):
    sys.exit("ME 2 is on: run this with ME 2 off (it tests the off-guard first)")
before = {i["number"] for i in s0["inputs"]}
for c in ("#0000FF", "#FF0000", "#00FF00"):
    f("AddInput", value="Colour|" + c)
    time.sleep(0.4)
time.sleep(1)
blue, red, green = sorted(i["number"] for i in state()["inputs"] if i["number"] not in before)
B, R, G = str(blue), str(red), str(green)
f("CutDirect", input=B); f("PreviewInput", input=R); time.sleep(0.4)

# --- off by default + off-guard
s = state()
rec("off by default: state me2 = {on: false}, no master", s.get("me2") == {"on": False} and "master" not in s, s.get("me2"))
rec("off: no me2Tally on inputs", all("me2Tally" not in i for i in s["inputs"]))
for fn, q in [("PreviewInput", {"input": G, "mix": "1"}), ("Cut", {"mix": "1"}), ("Fade", {"mix": "1"}),
              ("CutDirect", {"input": G, "mix": "1"}), ("OverlayInput1In", {"input": G, "mix": "1"}),
              ("FadeToBlack", {"mix": "1"}), ("CutBoth", {}), ("AutoBoth", {}), ("ME2Follow", {}), ("ME2Own", {}),
              ("MasterFadeToBlack", {}), ("MasterOverlay1In", {"input": G})]:
    r = f(fn, **q)
    rec(f"off-guard {fn}" + (" Mix=1" if q.get("mix") else ""), r.startswith("ERR ME 2 off"), r)
s = state()
rec("off-guard changed nothing (ME 1 Program/Preview, FTB)", s["program"] == blue and s["preview"] == red and not s["ftb"],
    (s["program"], s["preview"], s["ftb"]))
x = urllib.request.urlopen(API, timeout=15).read().decode()
rec("off: XML has no <mix> / <hmMaster>", "<mix " not in x and "<hmMaster" not in x)

# --- on
rec("ME2On", ok(f("ME2On")))
time.sleep(0.4)
s = state()
m = s.get("me2", {})
rec("ME2On: me2.on, starts with ME 1's Program/Preview", m.get("on") and m.get("program") == blue and m.get("preview") == red, m)
rec("ME2On twice is harmless", ok(f("ME2On")))
rec("Mix=1 PreviewInput", ok(f("PreviewInput", input=G, mix="1")))
time.sleep(0.3)
s = state()
rec("ME 2 Preview green, ME 1 Preview still red", s["me2"]["preview"] == green and s["preview"] == red, (s["me2"]["preview"], s["preview"]))
rec("tally: me2Tally 2 on ME 2 Preview", num(s, green).get("me2Tally") == 2, num(s, green))
rec("Mix=1 Cut", ok(f("Cut", mix="1")))
time.sleep(0.4)
s = state()
rec("ME 2 Program green, ME 1 Program still blue", s["me2"]["program"] == green and s["program"] == blue, (s["me2"]["program"], s["program"]))
rec("tally: me2Tally 1 on ME 2 Program, ME 1 tally untouched", num(s, green).get("me2Tally") == 1 and num(s, blue)["tally"] == 1)
rec("Mix=1 Fade", ok(f("Fade", input=R, mix="1", duration="300")))
time.sleep(0.8)
rec("Fade Mix=1 took red to ME 2", state()["me2"]["program"] == red)
rec("Mix=1 CutDirect", ok(f("CutDirect", input=B, mix="1")))
time.sleep(0.3)
rec("CutDirect Mix=1", state()["me2"]["program"] == blue)
rec("Mix=1 OverlayInput1In", ok(f("OverlayInput1In", input=G, mix="1")))
time.sleep(0.8)
s = state()
rec("ME 2 overlay 1 on, ME 1 overlay 1 not", s["me2"]["overlays"][0]["on"] and not any(o.get("on") and o.get("channel") == 1 for o in s["overlays"]),
    s["me2"]["overlays"][0])
f("OverlayInput1Out", mix="1"); time.sleep(0.8)
rec("Mix=1 FadeToBlack on", ok(f("FadeToBlack", mix="1")))
time.sleep(1.2)
s = state()
rec("ME 2 FTB on, ME 1 FTB off", s["me2"]["ftb"] and not s["ftb"], (s["me2"]["ftb"], s["ftb"]))
f("FadeToBlack", mix="1"); time.sleep(1.2)
rec("Mix=2 refused", f("Cut", mix="2").startswith("ERR Mix 2 not available"))
rec("ME2Follow", ok(f("ME2Follow")) and state()["me2"]["follow"])
rec("ME2Own", ok(f("ME2Own")) and not state()["me2"]["follow"])
f("PreviewInput", input=G); time.sleep(0.2)
rec("CutBoth", ok(f("CutBoth")))
time.sleep(0.5)
s = state()
rec("CutBoth: green on both MEs", s["program"] == green and s["me2"]["program"] == green, (s["program"], s["me2"]["program"]))

# --- Master
rec("MasterOverlay1In", ok(f("MasterOverlay1In", input=R)))
time.sleep(1.0)
s = state()
rec("Master overlay 1 in state", s["master"]["overlays"][0]["on"] and s["master"]["overlays"][0]["input"] == red, s["master"])
rec("tally: Master overlay counts on ME 1 (tally 1) and ME 2 (me2Tally 1)", num(s, red)["tally"] == 1 and num(s, red).get("me2Tally") == 1,
    num(s, red))
f("MasterOverlay1Out"); time.sleep(1.0)
rec("MasterFadeToBlack on", ok(f("MasterFadeToBlack")))
time.sleep(1.2)
rec("Master FTB in state", state()["master"]["ftb"])
f("MasterFadeToBlack"); time.sleep(1.2)
rec("Master FTB off", not state()["master"]["ftb"])

# --- off refused while in use (only when an output can be routed without starting anything: skipped otherwise)
outs = [o for o in s.get("outputs", []) if o.get("running")]
r = f("SetOutput2", value="ME2")
if ok(r) and any(o.get("bus") == 2 for o in outs):
    r = f("ME2Off")
    rec("ME2Off refused while Output 2 shows ME 2", r.startswith("ERR ME 2 in use"), r)
    rec("ME2Off Value=Force", ok(f("ME2Off", value="Force")) and not state()["me2"]["on"])
    f("SetOutput2", value="Program")
else:
    f("SetOutput2", value="Program")
    r = f("ME2Off")
    if r.startswith("ERR ME 2 in use"):      # the saved 3-step setup started an NDI/output: refusal is right
        rec("ME2Off refused while in use (saved setup)", True, r)
        r = f("ME2Off", value="Force")
    rec("ME2Off", ok(r))
time.sleep(0.4)
s = state()
rec("off again: me2 = {on: false}, Master gone, no me2Tally", s.get("me2") == {"on": False} and "master" not in s
    and all("me2Tally" not in i for i in s["inputs"]))
rec("ME2OnOff toggles on", ok(f("ME2OnOff")) and state()["me2"]["on"])
r = f("ME2OnOff")
if r.startswith("ERR ME 2 in use"): r = f("ME2Off", value="Force")
rec("ME2OnOff toggles off", ok(r) and not state()["me2"]["on"], r)

for n in (G, R, B):
    f("RemoveInput", input=n)
print(f"\nME 2 regression: {'all passed' if fails == 0 else str(fails) + ' failed'}")
sys.exit(1 if fails else 0)
