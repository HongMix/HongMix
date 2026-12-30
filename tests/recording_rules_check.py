#!/usr/bin/env python3
"""Rules a recording that runs depends on, read from the source (no Mac time needed): what the split at "New file every N minutes" may do,
and what an output that shows a Replay Delay channel gets as sound; and which DeckLink connector is opened.   recording_rules_check.py [repo folder]"""
import os, re, sys
R = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
out, eng = (open(os.path.join(R, "Sources/App/Engine", f), encoding="utf-8").read() for f in ("Outputs.swift", "SwitcherEngine.swift"))
fail = 0
def body(src, head):
    a = src.find(head)
    if a < 0: return ""
    i = src.index("{", a + len(head) - 1); n = 0
    for k in range(i, len(src)):
        n += (src[k] == "{") - (src[k] == "}")
        if n == 0: return re.sub(r"//.*", "", src[i:k + 1])
    return ""
def say(ok, what):
    global fail; fail += not ok; print("PASS" if ok else "FAIL", what)
def calls(b, name): return re.search(r"(?<![\w.])" + name + r"\(", b) is not None
stats, split = body(out, "func refreshStats() {"), body(out, "private func splitRecording() {")
say(bool(stats) and not calls(stats, "stop") and not calls(stats, "start"), "the once-a-second check never stops or starts a recording")
say("state == Int32(MC_STATE_RUNNING)" in stats, "a recording in error is left to its own restart")
say(bool(split) and not any(calls(split, x) for x in ("stop", "start", "restartRecordingFile")), "a split that fails leaves the recording alone")
say("mc_output_current_file" in split and "[folderNow, here]" in split, "the new file goes where the current one is when the folder is gone")
say("splitAgainAt" in split and "splitAgainAt" in stats, "a split that failed waits before the next try")
mc = body(eng, "private func splitMultiCorder(_ due: Set<UUID>) {")
say(bool(mc) and not calls(mc, "stopMultiCorder") and not calls(mc, "startMultiCorder") and calls(mc, "reopenISO"), "MultiCorder: only the input that cannot split is opened again")
iso = body(eng, "private func isoFile(for i: InputSource, folder: String, stamp: String) -> (path: String, ext: String) {")
say("freeFile(" in iso, "MultiCorder: no file name twice")
late = re.findall(r"let (?:id|late)\b[^{\n]*, r\.audioBus == 0[^{\n]*\{\n(.*?)\n +\} else if", eng, re.S)
say(len(late) == 2 and all(re.search(r"for _ in r\.extra \{ \w+\.append\(p\) \}", b) and "extra:" in b for b in late), "a Delay channel's recording: its delayed sound on every track, with and without the audio clock")
dl = open(os.path.join(R, "Sources/App/Engine/Inputs.swift"), encoding="utf-8").read()
say("DeckLinkDevice.locate(name: c.deckLinkName" in body(out, "func start(format: VideoFormat) -> String? {") and "DeckLinkDevice.locate(name: config.deckLinkName" in dl
    and "Int32(config.deckLinkIndex)" not in out + dl, "DeckLink: the saved device is looked up by its name and id, not only by its place")
# a disk that hangs: main waits a bounded time (SlowDisk), and nobody holds the lock of the file names meanwhile
rep = open(os.path.join(R, "Sources/App/Engine/Replay.swift"), encoding="utf-8").read()
for src, head, what in ((out, "private func nextRecordFile(in other: String? = nil) -> Result<(path: String, container: String), RecordFileError> {", "recording"),
                        (out, "func start(format: VideoFormat) -> String? {", "output with a delay on disk"),
                        (eng, "private func splitMultiCorder(_ due: Set<UUID>) {", "MultiCorder split"), (rep, "func startRecording() -> String? {", "Replay")):
    b = body(src, head)
    say("SlowDisk.makeFolder(" in b and "createDirectory(" not in b, f"{what}: the folder is made with a time limit")
say(len(re.findall(r"SlowDisk\.makeFolder\(", eng)) == 3 and len(re.findall(r"createDirectory\(", eng)) == 2, "MultiCorder: every folder is made with a time limit")
say("fileExists" not in body(out, "private static func reserve(_ path: String) -> Bool {") and "reservedLock" not in body(out, "static func freeFile(_ folder: String, _ name: String, _ ext: String) -> String {"), "file names: the disk is asked without the lock")
# cameras: some stop answering on USB after a quick stop and start
new = body(dl, "private func configureSession(retry: Bool = false) {")
say(0 < new.find("takeKept(") < new.find(".next(now:") < new.find("startRunning()"), "camera: taken over if it runs, else started only when its pause is over")
say(0 < new.find("watchErrors(s)") < new.find("startRunning()"), "camera: errors are heard from before the start")
say(dl[dl.index("final class CameraInput"):].count(".startRunning()") == 1, "camera: started in one place only")
print("recording rules:", "PASS" if not fail else f"FAIL {fail}"); sys.exit(fail > 0)
