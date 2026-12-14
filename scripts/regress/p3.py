import tlib, time, re, subprocess, os, glob, json
from tlib import api, rec, REG
R="Recording"
api("CutDirect", input="2")
s,t=api("SnapshotView", value=f"recordtest,{REG}/rec"); print("recordtest", s, t[:80])
s,t=api("StartRecording"); time.sleep(12); x=tlib.state(); r="<recording>True" in x
rec(R,"StartRecording", s==200 and r, t[:60])
s,t=api("StopRecording"); time.sleep(4)
rec(R,"StopRecording", s==200 and "<recording>False" in tlib.state(), t[:60])
files = sorted(glob.glob(REG+"/rec/**/*.*", recursive=True), key=os.path.getmtime)
print(files)
if files:
    f=files[-1]
    pr = subprocess.run(["ffprobe","-v","error","-show_entries","stream=codec_type,codec_name,width,height,r_frame_rate,channels,sample_rate:format=duration","-of","json",f],capture_output=True,text=True).stdout
    j=json.loads(pr); types=[x["codec_type"] for x in j["streams"]]; dur=float(j["format"]["duration"])
    vol = subprocess.run(["ffmpeg","-v","info","-i",f,"-af","volumedetect","-vn","-f","null","-"],capture_output=True,text=True).stderr
    mv = re.search(r"mean_volume: (-?[\d.]+|-inf) dB", vol)
    dec = subprocess.run(["ffmpeg","-v","error","-i",f,"-f","null","-"],capture_output=True,text=True).stderr
    rec(R,"Recorded file: video+audio, ~12s, decodes clean", "video" in types and "audio" in types and 9<dur<16 and not dec.strip() and mv and mv.group(1)!="-inf",
        f"{os.path.basename(f)} streams={[(x.get('codec_name'),x.get('width'),x.get('r_frame_rate'),x.get('channels')) for x in j['streams']]} dur={dur:.1f} mean_volume={mv.group(1) if mv else None} decodeErr={dec[:100]}")
else:
    rec(R,"Recorded file exists", False, "no file in "+REG+"/rec")
# streaming
ST="Streaming"
flv=REG+"/stream.flv"
if os.path.exists(flv): os.remove(flv)
ff = subprocess.Popen(["ffmpeg","-v","error","-listen","1","-i","rtmp://127.0.0.1:1935/live/test","-c","copy","-f","flv",flv],stdout=subprocess.DEVNULL,stderr=open(REG+"/rtmp.log","w"))
time.sleep(2)
s,t=api("StartStreaming"); time.sleep(5); x=tlib.state()
rec(ST,"StartStreaming (local RTMP)", s==200 and "<streaming>True" in x, t[:60])
outs = re.findall(r'<outputStats[^>]*>', x); print(outs)
time.sleep(57)
x=tlib.state(); outs = re.findall(r'<outputStats[^>]*Regress RTMP[^>]*>', x); print(outs)
s,t=api("StopStreaming"); time.sleep(4)
rec(ST,"StopStreaming", s==200 and "<streaming>False" in tlib.state(), t[:60])
try: ff.wait(10)
except Exception: ff.terminate()
if os.path.exists(flv):
    pr = subprocess.run(["ffprobe","-v","error","-show_entries","stream=codec_type,codec_name,width,height,r_frame_rate:format=duration","-of","json",flv],capture_output=True,text=True).stdout
    j=json.loads(pr); dur=float(j["format"].get("duration",0)); types=[x["codec_type"] for x in j["streams"]]
    dec = subprocess.run(["ffmpeg","-v","error","-i",flv,"-f","null","-"],capture_output=True,text=True).stderr
    rec(ST,"Received RTMP stream 60s: video+audio, decodes", "video" in types and "audio" in types and dur>55 and len(dec.strip())==0, f"dur={dur:.1f} streams={[(x.get('codec_name'),x.get('width'),x.get('r_frame_rate')) for x in j['streams']]} decErr={dec[:150]}")
else:
    rec(ST,"Received RTMP stream", False, open(REG+"/rtmp.log").read()[:300])
print("crashes", tlib.crashes(), "alive", tlib.alive())
