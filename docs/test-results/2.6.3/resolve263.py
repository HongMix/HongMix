import json, re, subprocess, sys
files = subprocess.run(["git","diff","--name-only","--diff-filter=U"],capture_output=True,text=True).stdout.split()
for f in files:
    if f == "Resources/en.json":
        ours = json.loads(subprocess.run(["git","show",":2:"+f],capture_output=True,text=True).stdout)
        theirs = json.loads(subprocess.run(["git","show",":3:"+f],capture_output=True,text=True).stdout)
        for k,v in theirs.items():
            if k not in ours: ours[k]=v
        open(f,"w").write("{\n"+",\n".join(f" {json.dumps(k,ensure_ascii=False)}: {json.dumps(v,ensure_ascii=False)}" for k,v in ours.items())+"\n}\n")
    else:
        s=open(f).read()
        s,n=re.subn(r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n', lambda m: m.group(1)+m.group(2), s, flags=re.S)
        open(f,"w").write(s); print(f, "hunks", n)
    subprocess.run(["git","add",f])
