"""Writes the lists for main.swift from the sources: localonly, kept, offered (all pickers and the functions list)."""
import json, re, sys
S = 'Sources/App/'
read = lambda p: open(p, encoding='utf-8').read()
names = lambda t: re.findall(r'"([A-Za-z0-9|]+)"', t)
def after(path, start, close=']'):
    t = read(path); i = t.index(start) + len(start); return t[i:t.index(close, i)]
local = [n.lower() for n in names(after(S + 'Engine/APIFunctions.swift', 'static let localOnly: Set<String> = ['))]
kept = sys.argv[2].split()
offered = []
for path, start in [('Engine/Shortcuts.swift', 'static let commonFunctions = ['), ('UI/SchedulerSheet.swift', 'static let commonFunctions = ['),
                    ('UI/MIDISettingsView.swift', 'static let common = ['), ('UI/MacroKeyEditor.swift', 'static let favourites = [')]:
    l = names(after(S + path, start)); assert len(l) > 5, path; offered += l
offered += [n.split('|')[0] for n in re.findall(r'"([A-Za-z0-9]+\|[^"]*)"', read(S + 'UI/MIDISettingsView.swift'))]
sys.path.insert(0, 'scripts')
import importlib.util
sp = importlib.util.spec_from_file_location('gen', 'scripts/gen-functions.py'); gen = importlib.util.module_from_spec(sp); sp.loader.exec_module(gen)
for f in json.load(open('docs/api/functions.json')):
    if f['section'] != 'Test hooks': offered += [x for a in [f['name']] + f.get('aliases', []) for x in gen.expand(a)]
seen, out = set(), []
for n in offered:
    if n.lower() not in seen and n.lower() not in kept: seen.add(n.lower()); out.append(n)
for n, l in (('localonly', local), ('kept', kept), ('offered', out)): open(sys.argv[1] + '/' + n, 'w').write('\n'.join(l) + '\n')
