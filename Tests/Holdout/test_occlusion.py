import copy
import unittest

from scripts.association import losses
from scripts.occlusion import challenge, comparison, describe
from scripts.independent import DATA
from scripts.quality import audit, frozen


class OcclusionTests(unittest.TestCase):
    def test_motion_replay_reports_misses_and_local_losses(self):
        spec, previous, current = comparison()
        result = audit(spec, spec["points"], current)
        self.assertEqual(result["metrics"]["Release"], [6, 8])
        self.assertEqual(result["metrics"]["Ball"], [40, 44])
        self.assertEqual(result["metrics"]["Shoulder"], [38, 44])
        self.assertEqual(result["metrics"]["False alarms"], [0, 5])
        self.assertEqual(result["metrics"]["Controls with pose"], [3, 5])
        self.assertEqual(result["locations"]["warm-3"]["shoulder"], "--++++")
        self.assertEqual(losses(spec, previous, current), [("warm-3", "shoulder")])

    def test_short_overhead_track_never_implies_lift_or_confirmed_release(self):
        spec, _, current = comparison()
        by_name = {p["file"]: p for p in current}
        for name in ("warm-2", "warm-3", "warm-6"):
            shot = by_name[name + ".mp4"]
            self.assertEqual(set(shot["timesMS"]), {"Release"})
            self.assertEqual(shot["assisted"], ["Release"])
        for name in ("blocked-a", "blocked-b"):
            self.assertNotIn("Release", by_name[name + ".mp4"]["timesMS"])
        self.assertEqual(len(spec["cases"]), 17)

    def test_challenge_first_run_is_separate_from_review_navigation(self):
        spec, first, review = challenge()
        self.assertEqual(sum(p["frames"] for p in first), 309)
        a, b = describe(spec, first), describe(spec, review)
        self.assertEqual(a, {"release": [0, 0], "false alarms": [0, 4], "layup release": [0, 1], "navigation only": {}})
        self.assertEqual(b["navigation only"], {"traffic-a.mp4": 39, "traffic-b.mp4": 30})
        self.assertEqual(b["release"], a["release"])
        self.assertEqual(b["false alarms"], a["false alarms"])
        self.assertEqual(first, [{k: v for k, v in p.items() if k != "flightReviewFrame"} for p in review])

    def test_bad_frame_is_not_a_valid_navigation_hint(self):
        spec, _, review = challenge()
        broken = copy.deepcopy(review)
        broken[0]["flightReviewFrame"] = broken[0]["frames"]
        with self.assertRaises(ValueError):
            describe(spec, broken)

    def test_review_navigation_is_separate_from_event_predictions(self):
        replay = frozen(DATA / "review-0.9.6.json",
                        "08af48549ee5ba1d3de5dc881355971d74420ace519f64e9b177cc36dbaf2beb")
        primary, _, baseline = comparison()
        contested, _, prior = challenge()
        by_name = {p["file"]: p for p in replay}
        self.assertEqual(len(replay), len(by_name))
        self.assertEqual(set(by_name), {p["file"] for p in baseline + prior})
        errors = {}
        for spec, previous in [(primary, baseline), (contested, prior)]:
            current = [by_name[p["file"]] for p in previous]
            for old, new in zip(previous, current):
                self.assertEqual(old["timesMS"], new["timesMS"])
                self.assertEqual(old["assisted"], new["assisted"])
            cues = describe(spec, current)["navigation only"]
            for case in spec["cases"]:
                name = case["id"] + ".mp4"
                if name in cues:
                    if case.get("action") == "pass":
                        self.assertNotIn("Release", case["frames"])
                        self.assertIn("Release", case["absent"])
                        self.assertFalse(by_name[name]["timesMS"])
                        continue
                    self.assertIn("Release", case["frames"])
                    self.assertFalse(by_name[name]["timesMS"])
                    errors[case["id"]] = cues[name] - case["frames"]["Release"]
        self.assertEqual(errors, {"blocked-a": 0, "blocked-b": -1, "traffic-b": 1})
