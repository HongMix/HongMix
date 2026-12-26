"""The app's own deck code (Replay.swift: the player, its inputs) between the stubs of head.swift and the test in tail.swift.
Works for 3.0.4 too, which has to fail."""
import re, sys
src, here, out = sys.argv[1:4]
t = open(src).read()
def region(a, b, must=True):
    i = t.find(a)
    if i < 0:
        assert not must, a
        return ""
    return t[i:t.index(b, i)]
engine = region("    private struct ChannelState {", "    private let lock = NSLock()")
engine += region("    // player\n", "    // background AI")
engine += region("    private var recCams = ", "    private func publishUI() {")
i = t.index("    private func pixelBuffer() -> CVPixelBuffer? {")
engine += t[i:t.index("\n    }\n", i) + 7]
i = t.index("    private func closeDecoders() {")
engine += t[i:t.index("\n    }\n", i) + 7]
engine += re.search(r"    private func firstFrame\(.*\n", t).group(0)
text = open(here + "/head.swift").read() + region("struct ReplayLate: Equatable {", "struct ReplayStatus", must=False) \
    + region("final class ReplayInput: InputSource {", "/// QC only (API TestReplayTrace)") \
    + open(here + "/tail.swift").read().replace("    // ENGINE\n", engine)
open(out, "w").write(text)
