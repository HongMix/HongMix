"""Reframed (9:16 / 1:1) stream outputs against a running HongMix with video on Program:
python3 tests/reframe/app_test.py <folder>. Streams to a local RTMP listener (ffmpeg), moves the crop while on air
(SetOutputCrop) and checks the received size and that the picture moved."""
import sys, os, time, subprocess, json, urllib.request, urllib.parse, urllib.error
A = "http://127.0.0.1:8088/api/"; OUT = sys.argv[1]; fails = 0
os.makedirs(OUT, exist_ok=True)
def f(fn, **q):
    q["Function"] = fn
    try: return urllib.request.urlopen(A + "?" + urllib.parse.urlencode(q), timeout=10).read().decode()
    except urllib.error.HTTPError as e: return "ERR " + e.read().decode()
def check(ok, m):
    global fails; print(("ok   " if ok else "FAIL ") + m); fails += 0 if ok else 1
def frame(path, t):
    r = subprocess.run(["ffmpeg", "-loglevel", "error", "-ss", str(t), "-i", path, "-frames:v", "1", "-vf", "scale=16:16:flags=area",
                        "-pix_fmt", "gray", "-f", "rawvideo", "-"], capture_output=True)
    return r.stdout
def case(name, aspect, fill, height, want, fx=False, codec=None):
    rx = f"{OUT}/{name}.flv"
    if os.path.exists(rx): os.remove(rx)
    url = "rtmp://127.0.0.1:19351/live/k"
    lst = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-y", "-listen", "1", "-i", url, "-c", "copy", rx])
    time.sleep(1)
    v = f"{url},{aspect},{fill},{height}" + (",fx" if fx else "") + ",start"
    check(f("TestReframeOutput", Value=v).startswith("Function completed"), f"{name}: start")
    time.sleep(3); f("SetOutputCrop", Value="Reframe Test,left")
    time.sleep(3); f("SetOutputCrop", Value="Reframe Test,right")
    time.sleep(3); f("SetOutputCrop", Value="Reframe Test,center")
    time.sleep(1)
    f("TestReframeOutput", Value=f"{url},{aspect},{fill},{height}")      # stops it
    try: lst.wait(10)
    except subprocess.TimeoutExpired: lst.kill()
    info = json.loads(subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height,codec_name",
                                      "-show_entries", "format=duration", "-of", "json", rx], capture_output=True, text=True).stdout or "{}")
    s = (info.get("streams") or [{}])[0]
    dur = float(info.get("format", {}).get("duration", 0))
    check((s.get("width"), s.get("height")) == want, f"{name}: received {s.get('width')}x{s.get('height')} (want {want[0]}x{want[1]}), {dur:.1f} s")
    if fill == "crop":
        a, b = frame(rx, 5), frame(rx, 8)
        diff = sum(abs(x - y) for x, y in zip(a, b)) / max(1, len(a))
        check(len(a) == 256 and diff > 6, f"{name}: left and right crops differ (mean diff {diff:.1f})")
check("Value=" in f("SetOutputCrop", Value="x"), "SetOutputCrop: bad value answered")
check("not found" in f("SetOutputCrop", Value="Nope,left"), "SetOutputCrop: unknown output answered")
case("v916-crop", "9:16", "crop", 0, (720, 1280))
case("v916-blur", "9:16", "blur", 0, (720, 1280))
case("sq-crop", "1:1", "crop", 1080, (1080, 1080))
case("v916-1920-fx", "9:16", "crop", 1920, (1080, 1920), fx=True)
print("FAILURES:", fails) if fails else print("ok — reframe app test")
sys.exit(1 if fails else 0)
