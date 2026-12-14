"""Unit tests for the HongMix stress runner's logic (python3 -m unittest discover tests/stress)."""
import os, sys, unittest
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "scripts", "stress"))
import stresslib as sl

XML = open(os.path.join(os.path.dirname(__file__), "fixture_state.xml")).read()


class ParseState(unittest.TestCase):
    def test_render_and_inputs(self):
        s = sl.parse_state(XML)
        self.assertEqual(s["render"]["avgMs"], 4.90)
        self.assertEqual(s["render"]["dropped"], 12)
        self.assertEqual(s["render"]["uiStallMs"], 28)
        self.assertEqual(s["format"], "1080p 50")
        self.assertEqual(s["recording"], True)
        self.assertEqual(len(s["inputs"]), 2)
        self.assertEqual(s["inputs"][0]["title"], "clip1.mp4")
        self.assertEqual(s["inputs"][0]["position"], 1500)
        self.assertTrue(s["inputs"][0]["loop"])
        self.assertEqual(s["active"], 1)

    def test_stats(self):
        s = sl.parse_state(XML)
        self.assertEqual(s["inputStats"][1]["mixUnderflows"], 4)
        self.assertEqual(s["inputStats"][1]["audioBufferMs"], 42.0)
        self.assertEqual(s["audioOut"]["Monitor"]["underflowCallbacks"], 3)
        self.assertEqual(s["inputStats"][1]["mixUnderflowsRingStarved"], 1)
        self.assertEqual(s["inputStats"][1]["mixUnderflowsSourceSilent"], 3)

    def test_audio_split(self):
        s = sl.parse_state(XML)
        a = sl.audio_underflows(s["inputStats"], s["audioOut"])
        self.assertEqual(a, {"total": 7, "starved": 4, "silent": 3, "split": True})   # 1 starved + 3 output callbacks
        # HongMix before 2.9.6: no split, everything counts as before
        old = {1: {"mixUnderflows": 4}}
        self.assertEqual(sl.audio_underflows(old, {}), {"total": 4, "starved": 4, "silent": 0, "split": False})
        self.assertIn("maxAudioRingStarvedDelta", sl._CRITERIA)
        self.assertEqual(s["outputs"]["Stress REC"]["reconnects"], 0)
        self.assertEqual(s["srt"][3]["bufferMs"], 200)

    def test_bad_xml_raises(self):
        with self.assertRaises(sl.StateError):
            sl.parse_state("<vmix><broken")


class Deltas(unittest.TestCase):
    def test_counter_delta_and_reset(self):
        self.assertEqual(sl.counter_delta(10, 25), 15)
        # a counter that went down (app restarted): the new value is the delta
        self.assertEqual(sl.counter_delta(40, 3), 3)

    def test_summary_baseline_peak_recovery(self):
        samples = [{"t": t, "render": {"avgMs": a, "maxMs": a * 2, "dropped": d, "uiStallMs": 0}, "cpu": c, "rssMB": 500 + t}
                   for t, a, d, c in [(0, 3, 0, 50), (10, 3, 0, 52), (20, 9, 4, 180), (30, 10, 9, 190), (40, 3.2, 9, 55)]]
        phases = {"baseline": (0, 15), "load": (15, 35), "recovery": (35, 50)}
        r = sl.summarize(samples, phases)
        self.assertAlmostEqual(r["baseline"]["renderAvgMs"], 3.0)
        self.assertEqual(r["load"]["renderAvgMsPeak"], 10)
        self.assertEqual(r["load"]["droppedDelta"], 9)
        self.assertEqual(r["recovery"]["droppedDelta"], 0)
        self.assertAlmostEqual(r["recovery"]["renderAvgMs"], 3.2)
        self.assertEqual(r["load"]["cpuPeak"], 190)


class Criteria(unittest.TestCase):
    def test_pass_and_fail_with_reasons(self):
        crit = {"maxDroppedDelta": 0, "maxRenderAvgMs": 10, "maxUiStallMs": 250}
        ok = sl.evaluate(crit, {"droppedDelta": 0, "renderAvgMsPeak": 4.0, "uiStallMsPeak": 30})
        self.assertEqual(ok, [])
        bad = sl.evaluate(crit, {"droppedDelta": 3, "renderAvgMsPeak": 12.0, "uiStallMsPeak": 30})
        self.assertEqual(len(bad), 2)
        self.assertTrue(any("maxDroppedDelta" in b for b in bad))

    def test_missing_measurement_is_a_failure_not_a_pass(self):
        bad = sl.evaluate({"maxDroppedDelta": 0}, {})
        self.assertEqual(len(bad), 1)
        self.assertIn("not measured", bad[0])


class ClipsAdvance(unittest.TestCase):
    def test_advancing_and_loop_wrap(self):
        self.assertTrue(sl.clip_advanced(1000, 3000, duration=20000))
        self.assertTrue(sl.clip_advanced(19000, 500, duration=20000))     # looped around
        self.assertFalse(sl.clip_advanced(5000, 5000, duration=20000))    # stuck
        self.assertFalse(sl.clip_advanced(19990, 19990, duration=20000))  # stuck at the end (no loop)


class Schedule(unittest.TestCase):
    def test_same_seed_same_actions(self):
        a = sl.schedule(seed=42, seconds=600, every=(5, 15), actions=["cut", "fade", "overlay"])
        b = sl.schedule(seed=42, seconds=600, every=(5, 15), actions=["cut", "fade", "overlay"])
        c = sl.schedule(seed=7, seconds=600, every=(5, 15), actions=["cut", "fade", "overlay"])
        self.assertEqual(a, b)
        self.assertNotEqual(a, c)
        self.assertTrue(all(0 <= t < 600 for t, _ in a))
        self.assertTrue(all(5 <= b2[0] - a2[0] <= 15 for a2, b2 in zip(a, a[1:])))


if __name__ == "__main__":
    unittest.main()
