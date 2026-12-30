"""The two intercom pages: no address, key or placeholder inside, the SDK pinned, the scripts parse (needs node).
The public page's Content-Security-Policy names its own script and style by hash: after editing it run
  python3 -I tests/intercom/check_pages.py --csp      (writes the policy into the page)"""
import base64, hashlib, re, shutil, subprocess, sys, os
PAGE = "Resources/intercom-phone.html"
def policy(s):
    h = lambda tag: "'sha256-" + base64.b64encode(hashlib.sha256(max(re.findall(rf"<{tag}>(.*?)</{tag}>", s, re.S), key=len).encode()).digest()).decode() + "'"
    sdk = re.search(r'<script src="(https://[^"]+)"', s)[1]
    # the SDK needs its handshake server and the list of relays; sound and picture go over WebRTC, which has no rule here
    if "<title>HongMix intercom hub" in s:                                  # the hidden page on the Mac; its server puts a local SDK in for offline tests
        return (f"default-src 'none'; script-src {h('script')} {sdk} 'self' blob:; worker-src blob:; media-src blob: mediastream:; connect-src 'self' ws://127.0.0.1:* wss://wss.vdo.ninja "
                "https://turnservers.vdo.ninja; base-uri 'none'; form-action 'none'")
    return (f"default-src 'none'; script-src {h('script')} {sdk}; style-src {h('style')}; img-src data:; "
            "connect-src wss://wss.vdo.ninja https://turnservers.vdo.ninja; base-uri 'none'; form-action 'none'")
CSP = r'(<meta http-equiv="Content-Security-Policy" content=")([^"]*)(">)'
if sys.argv[1] == "--csp":
    for f in (PAGE, "Resources/intercom-hub.html"):
        s = open(f, encoding="utf-8").read()
        new = re.sub(CSP, lambda m: m[1] + policy(s) + m[3], s, count=1)
        open(f, "w", encoding="utf-8").write(new)
    print("policy written"); sys.exit()
out, bad = sys.argv[1], []
pages = {n: open(f"Resources/{n}.html", encoding="utf-8").read() for n in ("intercom-hub", "intercom-phone")}
for n, s in pages.items():
    m = re.search(r"<!--sdk-->(?:<meta http-equiv=\"Content-Security-Policy\"[^>]*>\n)?<script src=\"https://cdn\.jsdelivr\.net/npm/@vdoninja/sdk@[\d.]+/[^\"]+\" integrity=\"sha384-[^\"]+\" crossorigin", s)
    if not m: bad.append(f"{n}: SDK line not pinned with a hash")
    if re.search(r"%%\w+%%", s): bad.append(f"{n}: placeholder left")
    code = re.sub(r"data:image/png;base64,[A-Za-z0-9+/=]+", "", s)
    ips = [x for x in re.findall(r"\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b", code) if x not in ("127.0.0.1", "0.0.0.0")]
    if ips: bad.append(f"{n}: address inside {ips}")
    js = max(re.findall(r"<script>(.*?)</script>", s, re.S), key=len)
    if shutil.which("node"):
        f = os.path.join(out, n + ".js"); open(f, "w", encoding="utf-8").write(js)
        r = subprocess.run(["node", "--check", f], capture_output=True, text=True)
        if r.returncode: bad.append(f"{n}: {r.stderr[:300]}")
p = pages["intercom-phone"]
for n, x in pages.items():
    m = re.search(CSP, x)
    if not m or m[2] != policy(x): bad.append(f"{n}: Content-Security-Policy does not match the page (run with --csp)")
if re.search(r'\sstyle="|\son\w+="', p): bad.append("phone page: inline style or handler, the policy blocks it")
for w in ("insertAdjacentHTML", "outerHTML", "document.write", "eval(", "new Function"):
    if w in p: bad.append(f"phone page: {w}")
for n, x in pages.items():
    if "innerHTML" in x: bad.append(f"{n}: innerHTML")
    if "_handleSDP" not in x or "d.fallback" not in x: bad.append(f"{n}: takes unsealed descriptions or messages from the handshake server")
if re.search(r"console\.|document\.title", p): bad.append("phone page: writes to the log or the title")
if "hm-intercom-page" not in p: bad.append("phone page: marker missing (the window looks for it)")
ids = set(re.findall(r'id="(\w+)"', p))
for i in set(re.findall(r"\bE\('(\w+)'\)", p)) | set(re.findall(r"\bput\('(\w+)'", p)):
    if i not in ids: bad.append(f"phone page: no element '{i}'")
for b in bad: print("FAIL:", b)
print("PASS: intercom pages" if not bad else f"{len(bad)} failed")
sys.exit(1 if bad else 0)
