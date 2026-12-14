"""Logic for the HongMix stress runner: parse the API's XML state, counter deltas, phase summaries,
pass criteria and a seeded action schedule. Pure functions only (tests/stress/test_stresslib.py)."""
import random
import statistics
import xml.etree.ElementTree as ET


class StateError(Exception):
    """The API answered something that is not HongMix's XML state."""


def _num(v, kind=float, default=None):
    if v is None or v == "":
        return default
    try:
        return kind(v)
    except ValueError:
        try:
            return kind(float(v))
        except ValueError:
            return default


def _bool(v):
    return str(v).lower() == "true"


def _attrs(el, ints=(), floats=(), bools=()):
    out = {}
    for k, v in el.attrib.items():
        if k in ints:
            out[k] = _num(v, int)
        elif k in floats:
            out[k] = _num(v, float)
        elif k in bools:
            out[k] = _bool(v)
        else:
            out[k] = v
    return out


def parse_state(xml_text):
    """The /api/ XML state as plain dicts (only the parts the runner measures)."""
    try:
        root = ET.fromstring(xml_text)
    except ET.ParseError as e:
        raise StateError(f"XML: {e}") from e
    if root.tag != "vmix":
        raise StateError(f"unexpected root <{root.tag}>")
    s = {"format": root.findtext("format"), "inputs": [], "inputStats": {}, "audioOut": {}, "outputs": {}, "srt": {}}
    s["active"] = _num(root.findtext("active"), int)
    s["preview"] = _num(root.findtext("preview"), int)
    s["recording"] = _bool(root.findtext("recording"))
    s["fullscreen"] = _bool(root.findtext("fullscreen"))
    inputs = root.find("inputs")
    for el in (inputs if inputs is not None else []):
        if el.tag != "input":
            continue
        s["inputs"].append(_attrs(el, ints=("number", "position", "duration", "volume"),
                                  floats=("meterF1", "meterF2"), bools=("loop", "muted")))
    for el in root.iter("inputStats"):
        a = _attrs(el, ints=("number", "late", "sourceDropped", "audioWritten", "audioRead", "audioShortReads",
                             "mixPrimes", "mixUnderflows", "mixUnderflowsSourceSilent", "mixUnderflowsRingStarved",
                             "audioJitterExtraMs", "audioSkips", "audioRealignWaits", "w", "h"),
                   floats=("fps", "measuredFps", "jitterMs", "maxGapMs", "audioBufferMs", "maxProgramFrameAgeMs",
                           "audioWriteMaxGapMs", "ndiVideoCallbackMaxMs", "ndiAudioGapMaxMs", "audioSkipMaxMs",
                           "videoAVDelayMs"),
                   bools=("signalLost",))
        s["inputStats"][a.get("number")] = a
    for el in root.iter("audioOutputStats"):
        a = _attrs(el, ints=("underflowCallbacks", "underflowFrames", "primingSilenceFrames"), floats=("queuedMs",))
        s["audioOut"][a.get("name")] = a
    for el in root.iter("outputStats"):
        a = _attrs(el, ints=("state", "reconnects", "uptime", "spills", "delayMs"), bools=("diskWarning", "mainDiskFailed"))
        s["outputs"][a.get("name")] = a
    for el in root.iter("srtStats"):
        a = _attrs(el, ints=("input", "lost", "retrans", "dropped", "bufferMs", "latencyMs"),
                   floats=("rttMs", "rateMbps", "lossPct"))
        if a.get("input") is not None:
            s["srt"][a["input"]] = a
    r = root.find("renderStats")
    if r is None:
        raise StateError("no <renderStats> (old HongMix?)")
    s["render"] = _attrs(r, ints=("dropped", "outputMonitorFps"), floats=("avgMs", "maxMs", "uiStallMs"))
    s["render"]["uiStallMs"] = s["render"].get("uiStallMs") or 0
    return s


def audio_underflows(input_stats, audio_out):
    """2.9.6 split of audio underflows (counters, summed over inputs):
    - starved: inputs whose sound arrived (late) but HongMix's ring ran dry, plus CoreAudio output underflow
      callbacks — the HongMix-side count the verdict uses;
    - silent: the source sent no audio (stall, flap, loss): reported, not a HongMix regression;
    - total: every input underflow + output callbacks (the pre-2.9.6 measure).
    HongMix before 2.9.6 has no split: then starved = total and split = False."""
    ins = list(input_stats.values())
    out = sum((x.get("underflowCallbacks") or 0) for x in audio_out.values())
    total = sum((x.get("mixUnderflows") or 0) for x in ins) + out
    split = any("mixUnderflowsRingStarved" in x for x in ins)
    if not split:
        return {"total": total, "starved": total, "silent": 0, "split": False}
    starved = sum((x.get("mixUnderflowsRingStarved") or 0) for x in ins) + out
    silent = sum((x.get("mixUnderflowsSourceSilent") or 0) for x in ins)
    return {"total": total, "starved": starved, "silent": silent, "split": True}


def counter_delta(before, after):
    """Growth of a counter; a counter that went down (app restarted) counts from zero."""
    if before is None or after is None:
        return None
    return after - before if after >= before else after


def summarize(samples, phases):
    """Per phase (name → (t0, t1) seconds): averages, peaks and counter deltas of the samples inside it."""
    out = {}
    for name, (t0, t1) in phases.items():
        inside = [x for x in samples if t0 <= x["t"] < t1]
        if not inside:
            out[name] = {"samples": 0}
            continue
        # the drop counter is cumulative: the last sample before the phase is its starting point
        before = [x for x in samples if x["t"] < t0]
        start = before[-1] if before else inside[0]
        avg = [x["render"]["avgMs"] for x in inside if x["render"].get("avgMs") is not None]
        mx = [x["render"]["maxMs"] for x in inside if x["render"].get("maxMs") is not None]
        stall = [x["render"].get("uiStallMs", 0) for x in inside]
        cpu = [x["cpu"] for x in inside if x.get("cpu") is not None]
        rss = [x["rssMB"] for x in inside if x.get("rssMB") is not None]
        dd = counter_delta(start["render"].get("dropped"), inside[-1]["render"].get("dropped"))
        out[name] = {
            "samples": len(inside),
            "renderAvgMs": round(statistics.mean(avg), 3) if avg else None,
            "renderAvgMsPeak": max(avg) if avg else None,
            "renderMaxMsPeak": max(mx) if mx else None,
            "uiStallMsPeak": max(stall) if stall else None,
            "droppedDelta": dd,
            "cpuAvg": round(statistics.mean(cpu), 1) if cpu else None,
            "cpuPeak": max(cpu) if cpu else None,
            "rssMBStart": rss[0] if rss else None,
            "rssMBPeak": max(rss) if rss else None,
            "rssMBEnd": rss[-1] if rss else None,
        }
    return out


# criterion → (measurement key, comparison)
_CRITERIA = {
    "maxDroppedDelta": ("droppedDelta", "le"),
    "maxRenderAvgMs": ("renderAvgMsPeak", "le"),
    "maxRenderMaxMs": ("renderMaxMsPeak", "le"),
    "maxUiStallMs": ("uiStallMsPeak", "le"),
    "maxAudioUnderflowDelta": ("audioUnderflowDelta", "le"),          # all underflows (before 2.9.6)
    "maxAudioRingStarvedDelta": ("audioRingStarvedDelta", "le"),      # 2.9.6: HongMix-side only
    "maxRssGrowthMB": ("rssGrowthMB", "le"),
    "maxOutputReconnects": ("outputReconnects", "le"),
    "minClipsAdvancingPct": ("clipsAdvancingPct", "ge"),
    "maxRecordingDecodeErrors": ("recordingDecodeErrors", "le"),
    "maxCpuAvg": ("cpuAvg", "le"),
}


def evaluate(criteria, measured):
    """Failures (empty = pass). A criterion whose measurement is missing fails: no measurement is no proof."""
    fails = []
    for name, limit in criteria.items():
        if name not in _CRITERIA or limit is None:
            continue
        key, cmp = _CRITERIA[name]
        v = measured.get(key)
        if v is None:
            fails.append(f"{name}: {key} not measured")
        elif cmp == "le" and v > limit:
            fails.append(f"{name}: {key} = {v} > {limit}")
        elif cmp == "ge" and v < limit:
            fails.append(f"{name}: {key} = {v} < {limit}")
    return fails


def clip_advanced(before_ms, after_ms, duration):
    """A looping clip keeps playing: its position moved forward, or wrapped around to the start."""
    if before_ms is None or after_ms is None:
        return False
    if after_ms > before_ms:
        return True
    return after_ms < before_ms and duration and before_ms > duration * 0.5 and after_ms < duration * 0.5


def schedule(seed, seconds, every, actions):
    """Reproducible list of (time, action): one action every `every` = (min, max) seconds."""
    rng = random.Random(seed)
    out, t = [], float(rng.uniform(*every))
    while t < seconds:
        out.append((round(t, 2), rng.choice(actions)))
        t += rng.uniform(*every)
    return out
