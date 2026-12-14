import json
import unittest
from scripts.holdout import VALIDATION, VALIDATION_SHA
from scripts.quality import FOLDER, POINTS_SHA, TARGETS, audit, blockers, frozen, localize, lost_hits, recovered_timing


class QualityTests(unittest.TestCase):
    def setUp(self):
        self.grid = {"size": [200, 100], "first": 0, "step": 1,
                     "ball": [[90, 50, 10], [90, 50, 10], None],
                     "shoulder": [[100, 50]] * 3}
        self.p = {"file": "a.mp4", "frames": 3, "poseFrames": 2, "modelFrames": 3,
                  "timesMS": {}, "locations": [
                      {"ball": [0.5, 0.5], "shoulder": [0.5, 0.5]}, {},
                      {"ball": [0.5, 0.5], "shoulder": [0.55, 0.5]}]}

    def test_geometry_and_gaps(self):
        self.assertEqual(localize(self.grid, self.p), {"ball": "+-F", "shoulder": "+-x"})
        self.p["locations"][0] = {"ball": [0.51, 0.5], "radius": 1}
        self.p["locations"][2] = {}
        self.assertEqual(localize(self.grid, self.p)["ball"], "x-_")

    def test_incomplete_and_corrupt_trace(self):
        self.p["locations"][0]["ball"] = [float("nan"), 0.5]
        with self.assertRaises(ValueError):
            localize(self.grid, self.p)
        self.p["locations"].pop(0)
        with self.assertRaises(ValueError):
            localize(self.grid, self.p)
        del self.p["locations"]
        with self.assertRaises(ValueError):
            localize(self.grid, self.p)

    def test_metrics_include_misses_and_count_controls_once(self):
        spec = {"fps": 30, "toleranceFrames": 2, "cases": [
            {"id": "a", "category": "Solo", "start": 0, "end": 3,
             "frames": {"Release": 2}, "absent": []},
            {"id": "b", "category": "No shot", "start": 0, "end": 3,
             "frames": {}, "absent": ["Ball lift", "Release"]}]}
        control = dict(self.p, file="b.mp4", poseFrames=0, timesMS={"Ball lift": 0, "Release": 33})
        metrics = audit(spec, {"a": self.grid}, [self.p, control])["metrics"]
        self.assertEqual(metrics["Ball"], [1, 2])
        self.assertEqual(metrics["Release"], [0, 1])
        self.assertEqual(metrics["False alarms"], [1, 1])
        self.assertEqual(metrics["Controls with pose"], [0, 1])
        self.assertIn("Missing control poses", blockers(metrics))
        self.assertIn("Takeoff", blockers(metrics))

    def test_hit_swaps_and_false_tracks(self):
        baseline = {"clip": {"ball": "+x_", "shoulder": "++-"}}
        current = {"clip": {"ball": "x+F", "shoulder": "+++"}}
        self.assertEqual(lost_hits(baseline, current), [("clip", "ball")])
        current["clip"]["ball"] = "++F"
        self.assertEqual(lost_hits(baseline, current), [("clip", "ball")])
        history = json.loads((FOLDER/"results.json").read_text())
        for old, new in [("0.9", "0.9.1"), ("0.9.1", "0.9.2"), ("0.9.2", "0.9.3")]:
            self.assertEqual(lost_hits(history[old]["locations"], history[new]["locations"]), [])

    def test_flight_review_is_not_a_release(self):
        saved = json.loads((FOLDER/"replay-0.9.2.json").read_text())
        shot = next(p for p in saved if p["file"] == "two-balls.mp4")
        self.assertIn(shot["ballReviewFrame"], range(shot["frames"]))
        self.assertNotIn("Release", shot["timesMS"])
        self.assertEqual(shot["assisted"], ["Ball lift"])
        self.assertNotIn("wristFrames", shot)

    def test_recovered_wrist_timing_and_shortcuts(self):
        spec = frozen(VALIDATION/"manifest.json", VALIDATION_SHA)
        case = next(c for c in spec["cases"] if c["id"] == "two-balls")
        saved = json.loads((FOLDER/"replay-0.9.3.json").read_text())
        shot = next(p for p in saved if p["file"] == "two-balls.mp4")
        self.assertTrue(recovered_timing(shot, case, spec))
        self.assertNotEqual(shot["ballReviewFrame"], round(shot["timesMS"]["Release"]*spec["fps"]/1000))
        self.assertFalse(recovered_timing(dict(shot, assisted=["Ball lift"]), case, spec))
        for ms in (None, float("nan"), 2000):
            modified = dict(shot, timesMS={**shot["timesMS"], "Release": ms})
            self.assertFalse(recovered_timing(modified, case, spec))
        shot["timesMS"]["Landing"] = 1300
        self.assertFalse(recovered_timing(shot, case, spec))

    def test_development_cannot_qualify(self):
        metrics = {k: [v, 100] for k, v in TARGETS.items()}
        metrics.update({"False alarms": [3, 100], "Controls with pose": [100, 100]})
        self.assertEqual(len(blockers(metrics)), 2)
        metrics["Release"] = [94, 100]
        metrics["False alarms"] = [4, 100]
        self.assertIn("Release", blockers(metrics))
        self.assertIn("False alarms", blockers(metrics))
        self.assertEqual(len(frozen(FOLDER/"points.json", POINTS_SHA)), 5)
