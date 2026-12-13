#!/usr/bin/env python3
"""Check docs/manual/{en,ko}: relative links and images resolve, anchors exist, EN/KO file lists match."""
import re,os,sys,glob
root=sys.argv[1] if len(sys.argv)>1 else 'docs/manual'
def slug(h):
    h=re.sub(r'\[([^\]]*)\]\([^)]*\)',r'\1',h); h=re.sub(r'<[^>]+>','',h)
    h=re.sub(r'[*`]','',h).strip().lower(); h=re.sub(r'[^\w\- ]','',h); return h.replace(' ','-')
def anchors(p):
    a=set();cnt={};fence=False
    for l in open(p,encoding='utf-8'):
        if l.startswith('```'): fence=not fence
        if fence: continue
        m=re.match(r'#{1,6} (.*)',l)
        if m:
            s=slug(m.group(1));n=cnt.get(s,0);cnt[s]=n+1;a.add(s if n==0 else f'{s}-{n}')
    return a
errs=[];n=0
files=sorted(glob.glob(os.path.join(root,'*','*.md')))
for p in files:
    t=open(p,encoding='utf-8').read()
    t=re.sub(r'```.*?```','',t,flags=re.S)
    refs=re.findall(r'\]\(([^)\s]+)\)',t)+re.findall(r'<img[^>]*src="([^"]+)"',t)+re.findall(r'<a[^>]*href="([^"]+)"',t)
    for r in refs:
        if re.match(r'(https?|mailto):',r): continue
        n+=1
        path,_,frag=r.partition('#')
        tgt=os.path.normpath(os.path.join(os.path.dirname(p),path)) if path else p
        if not os.path.exists(tgt): errs.append(f'{p}: missing {r}');continue
        if frag and tgt.endswith('.md') and frag not in anchors(tgt): errs.append(f'{p}: bad anchor {r}')
langs=sorted(d for d in os.listdir(root) if os.path.isdir(os.path.join(root,d)) and d in('en','ko'))
L={d:sorted(os.listdir(os.path.join(root,d))) for d in langs}
if L.get('en')!=L.get('ko'): errs.append(f'file lists differ: {set(L["en"])^set(L["ko"])}')
print(f'{len(files)} files, {n} relative refs checked, {len(errs)} problems')
for e in errs: print(' ',e)
sys.exit(1 if errs else 0)
