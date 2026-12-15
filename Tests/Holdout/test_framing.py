import copy
import unittest

from scripts.framing import DATA, RESULTS, audit, frozen, manifest, variants


class FramingTests(unittest.TestCase):
    def setUp(self):
        self.spec = manifest()
        self.records = frozen(DATA / "framing-0.9.8.json", RESULTS)

    def test_first_release_run_is_separate_from_render_stability(self):
        before, after = [audit(self.spec, self.records[k]) for k in ("before", "after")]
        for run in (before, after):
            self.assertEqual(run["original"], [4, 4])
            self.assertEqual(run["automatic"], 0)
            self.assertEqual(run["false_alarms"], [0, 2])
        self.assertEqual(before["renders"], [11, 12])
        self.assertEqual(after["renders"], [12, 12])
        self.assertEqual(before["lift_frames"], {"red-a": [28, 19, 20, 19], "red-b": [18, 25, 24, 18]})
        self.assertEqual(after["lift_frames"], {"red-a": [20, 19, 20, 19], "red-b": [18, 18, 18, 18]})
        for p in self.records["after"]:
            if p["file"].startswith(("red-c", "red-d")):
                self.assertNotIn("Ball lift", p["timesMS"])
            if "Ball lift" in p["timesMS"]:
                self.assertIn("Ball lift", p["assisted"])

    def test_mirrors_change_hand_without_retiming_shot(self):
        source = {c["id"]: c for c in self.spec["cases"]}
        for render in variants(self.spec):
            key, tag = render["id"].rsplit("-", 1)
            self.assertEqual(render["hand"], "Left" if tag == "mirror" else "Right")
            for field in ("start", "end", "frames", "source"):
                self.assertEqual(render[field], source[key][field])

    def test_reject_incomplete_or_corrupted_benchmark(self):
        for change in ({"timesMS": {"Release": float("nan")}}, {"modelFrames": 0},
                       {"assisted": ["Missing"]}, {"file": "unlabeled.mp4"}):
            rows = copy.deepcopy(self.records["after"])
            rows[0].update(change)
            with self.assertRaises(ValueError):
                audit(self.spec, rows)
