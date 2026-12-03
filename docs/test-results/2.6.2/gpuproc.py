# Per-process GPU use over N seconds from ioreg AGXDeviceUserClient accumulatedGPUTime (ns).
import subprocess,re,sys,time,collections
def snap():
    out=subprocess.run(['ioreg','-l','-w0','-r','-c','AGXDeviceUserClient'],capture_output=True,text=True).stdout
    acc=collections.Counter()
    for blk in out.split('+-o ')[1:]:
        m=re.search(r"\"IOUserClientCreator\" = \"pid (\d+), ([^\"]+)\"",blk); ts=re.findall(r"\"accumulatedGPUTime\"=(\d+)",blk)
        if m and ts: acc[(int(m.group(1)),m.group(2))]+=sum(int(x) for x in ts)
    return acc
n=float(sys.argv[1]) if len(sys.argv)>1 else 8
a=snap(); t0=time.time(); time.sleep(n); b=snap(); dt=time.time()-t0
rows=sorted(((b[k]-a.get(k,0))/1e9/dt*100,k) for k in b)
for pct,(pid,name) in reversed(rows[-6:]): print(f"{pct:5.1f}% {pid} {name}")
