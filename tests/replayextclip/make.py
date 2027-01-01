"""The app's own deck code (Replay.swift) and its commands between the stubs of tests/replaydecks/head.swift and this test."""
import re, sys
root, here, out = sys.argv[1:4]
t = open(root + "/Sources/App/Engine/Replay.swift").read()
def region(a, b):
    i = t.index(a)
    return t[i:t.index(b, i)]
def func(a):
    i = t.index(a)
    return t[i:t.index("\n    }\n", i) + 7]
engine = region("    private struct ChannelState {", "    private let lock = NSLock()")
engine += region("    // player\n", "    // background AI")
engine += region("    private var recCams = ", "    // MARK: AI slow motion")
engine += region("    nonisolated(unsafe) private var filesOn", "    /// Hooks started so far")
engine += region("    func goLive(", "    /// Main thread: CAM slot `k`")
engine += region("    @discardableResult\n    func setCamera(", "    /// Main thread: a Delay channel's camera is saved")
engine += region("    /// channels nil = the selected decks.", "    /// Plays the last event on the clip channel")
engine += region("    /// lock: oldest frame an ordinary replay", "    /// lock: oldest frame a delay channel")
for f in ["    private func pixelBuffer() -> CVPixelBuffer? {", "    private func closeDecoders() {", "    private func closeStore() {", "    func seekTimeline(", "    private func timerTick() {"]:
    engine += func(f)
engine += re.search(r"    private func firstFrame\(.*\n", t).group(0)
head = open(root + "/tests/replaydecks/head.swift").read()
head = re.sub(r"struct ReplayReturn \{\}\n|.*final class FrameBlender .*\n", "", head)
ai = open(root + "/Sources/App/Engine/ReplayAI.swift").read()
i = ai.index("final class FrameBlender {")
head += "import CoreImage\nimport Metal\n" + ai[i:ai.index("\n}\n", i) + 3]
text = head + region("struct ReplayEvent:", "struct ReplayStatus") + region("final class ReplayInput: InputSource {", "/// QC only (API TestReplayTrace)") \
    + open(here + "/tail.swift").read().replace("    // ENGINE\n", engine)
open(out, "w").write(text)
