# Data source extras in the running app: column by name, format, columns moved, rows <-> columns, loop.
import sys, time, urllib.request, urllib.parse, xml.etree.ElementTree as ET
D = sys.argv[1]; A = "http://127.0.0.1:8088/api/"
fails = 0
def api(fn, **kw):
    q = urllib.parse.urlencode(dict(Function=fn, **kw))
    return urllib.request.urlopen(A + "?" + q, timeout=10).read().decode()
def texts():
    r = ET.fromstring(urllib.request.urlopen(A, timeout=10).read())
    i = r.find("inputs")[0]
    return {t.get("name"): (t.text or "") for t in i.findall("text")}
def check(ok, msg):
    global fails
    print(("ok   " if ok else "FAIL ") + msg); fails += 0 if ok else 1
csv = D + "/riders.csv"
open(csv, "w").write("Naam,Club,Punten\nAnna,HV,72\nBram,RV,65\nCor,ZV,80\n")
api("AddInput", Value="Title|ltTwoLine"); time.sleep(1)
fields = list(texts().keys()); print("fields", fields)
f1, f2 = fields[0], fields[1]
api("DataSourceAdd", Value="Ruiters," + csv); time.sleep(2)
print(api("DataSourceBind", Input="1", SelectedName=f1, Value="Ruiters,Naam", Format="Ruiter: {0} ({Club})"))
print(api("DataSourceBind", Input="1", SelectedName=f2, Value="Ruiters,Punten,text"))
time.sleep(1.5)
t = texts(); check(t[f1] == "Ruiter: Anna (HV)" and t[f2] == "72", "name + format: %r" % t)
api("DataSourceSelectRow", Value="Ruiters,Tabel,2"); time.sleep(1)
t = texts(); check(t[f1] == "Ruiter: Cor (ZV)" and t[f2] == "80", "row 3: %r" % t)
open(csv, "w").write("Punten,Naam,Club\n72,Anna,HV\n65,Bram,RV\n80,Cor,ZV\n")   # columns moved
time.sleep(7)
t = texts(); check(t[f1] == "Ruiter: Cor (ZV)" and t[f2] == "80", "columns moved, still right: %r" % t)
# loop off: next on the last row stays; auto next with loop off stops
api("DataSourceLoopOff", Value="Ruiters"); api("DataSourceAutoNextOn", Value="Ruiters")
time.sleep(12)
t = texts(); check(t[f2] == "80", "loop off: auto next stays on the last row: %r" % t)
api("DataSourceLoopOn", Value="Ruiters"); time.sleep(11)
t = texts(); check(t[f2] in ("72", "65"), "loop on: wraps to the first rows: %r" % t)
api("DataSourceAutoNextOff", Value="Ruiters")
# rows <-> columns
open(csv, "w").write("Veld,Waarde\nNaam,Dina\nClub,KV\nPunten,91\n")
api("DataSourceTransposeOn", Value="Ruiters"); api("DataSourceSelectRow", Value="Ruiters,Tabel,0"); time.sleep(7)
t = texts(); check(t[f1] == "Ruiter: Dina (KV)" and t[f2] == "91", "rows <-> columns: %r" % t)
print("FAILURES:", fails); sys.exit(1 if fails else 0)
