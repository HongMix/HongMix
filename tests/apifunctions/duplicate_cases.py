"""Swift takes the first matching `case`: a second case with the same string is dead code, and a hardened copy of a
function once sat unused that way. Fails on any repeated string label inside one switch.
  python3 -I tests/apifunctions/duplicate_cases.py [file.swift …]"""
import re, sys

# strings and comments, so braces and colons inside them don't count
TOKEN = re.compile(r'"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)


def duplicates(src):
    strings = []

    def mask(m):
        if m[0][0] != '"':
            return re.sub(r"[^\n]", " ", m[0])
        strings.append(m[0][1:-1])
        return f"\x01{len(strings) - 1}\x01"
    code = TOKEN.sub(mask, src)
    found, stack = [], []          # stack: one entry per open brace; a dict for a switch body, else None
    opening = False
    for m in re.finditer(r"\bswitch\b|\bcase\b|[{}]", code):
        t = m[0]
        if t == "switch":
            opening = True
        elif t == "{":
            stack.append({} if opening else None)
            opening = False
        elif t == "}":
            stack.pop()
        elif stack and stack[-1] is not None:      # a `case` of the switch itself (not `if case`, not an enum)
            label = re.match(r'((?:\s*\x01\d+\x01\s*,?)+)\s*(:|where\b)', code[m.end():])
            for n in re.findall(r"\x01(\d+)\x01", label[1] if label else ""):
                name, line = strings[int(n)], code.count("\n", 0, m.start()) + 1
                if name in stack[-1]:
                    found.append((name, stack[-1][name], line))
                if label[2] == ":":                   # a `where` case leaves the label to a later one
                    stack[-1].setdefault(name, line)
    return found


bad = 0
for path in sys.argv[1:] or ["Sources/App/Engine/APIFunctions.swift"]:
    for name, first, again in duplicates(open(path, encoding="utf-8").read()):
        print(f'  {path}:{again}: case "{name}" is dead code, line {first} takes it')
        bad += 1
print(f"duplicate case labels: {bad or 'none'}")
sys.exit(1 if bad else 0)
