"""HongMix release functional regression: the item-by-item cases (149 in 2.9.6) plus the ME 2 cases.
Runs against an already running HongMix TEST build on 127.0.0.1:8088 (API on, local); it never starts or quits it.

  python3 scripts/regress/run_all.py                 # stage 1: p1 … p6 + tests/me2/regress_me2.py
  python3 scripts/regress/run_all.py p7              # after a relaunch with mixerMuteOnly / ndiReceiveUYVY / outputsShowSource on
  python3 scripts/regress/run_all.py p8              # after a relaunch with chromiumOutOfProcess on
  python3 scripts/regress/run_all.py p1 p2 me2       # any subset, in the given order

Before: back up the operator's settings (both defaults domains + Application Support), then
HONGMIX_PREFS_BACKED_UP=1 scripts/regress/setprefs.sh, python3 scripts/regress/mkproject.py, and start the test build
(`open -g -n <app>`, never steal focus). The Browser cases need the animated test page served on 127.0.0.1:8767:
`python3 -m http.server 8767 --bind 127.0.0.1 --directory scripts/regress/web` (3.0.1: page kept in the repo). Afterwards restore the backup byte-for-byte and delete the test folder.
Results go to $HONGMIX_REGRESS_OUT/results.jsonl (see tlib.py); exit 1 on any FAIL.
"""
import json, os, re, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import tlib

STAGE1 = ["p1", "p2", "p3", "p4", "p5", "p6", "me2"]


def run(step):
    if step == "me2":   # ME 2 cases: PASS/FAIL lines go into the same results file
        script = os.path.join(tlib.REPO, "tests", "me2", "regress_me2.py")
        p = subprocess.run([sys.executable, script], capture_output=True, text=True)
        sys.stdout.write(p.stdout); sys.stderr.write(p.stderr)
        for line in p.stdout.splitlines():
            m = re.match(r"(PASS|FAIL) ME 2 / (.*?)(?: : (.*))?$", line)
            if m:
                with open(tlib.RESULTS, "a") as f:
                    f.write(json.dumps({"area": "ME 2 (2.9.6)", "name": m.group(2), "pass": m.group(1) == "PASS",
                                        "detail": (m.group(3) or "")[:400]}, ensure_ascii=False) + "\n")
        return
    subprocess.run([sys.executable, os.path.join(HERE, step + ".py")], cwd=HERE)


def main():
    steps = sys.argv[1:] or STAGE1
    if not tlib.alive():
        raise SystemExit("HongMix test build is not answering on 127.0.0.1:8088")
    tlib.ours_only()   # refuses when the operator's own HongMix is the one running
    start = sum(1 for _ in open(tlib.RESULTS)) if os.path.exists(tlib.RESULTS) else 0
    for s in steps:
        print(f"== {s}", flush=True)
        run(s)
    rows = [json.loads(l) for l in open(tlib.RESULTS).read().splitlines()[start:] if l.strip()]
    fails = [r for r in rows if not r["pass"]]
    print(f"\n{len(rows) - len(fails)} pass, {len(fails)} fail  (crashes: {tlib.crashes()}, alive: {tlib.alive()})")
    for r in fails:
        print("FAIL", r["area"], "/", r["name"], ":", r["detail"][:160])
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
