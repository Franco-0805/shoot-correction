import copy
import unittest

from scripts.occlusion import challenge, comparison, describe
from scripts.separation import report, saved
from scripts.quality import frozen
from scripts.independent import DATA


class SeparationTests(unittest.TestCase):
    def test_new_estimates_need_confirmation_and_never_add_other_landmarks(self):
        rows, _ = saved()
        self.assertEqual(len(rows), 22)
        observed = {}
        for spec, _, previous in (comparison(), challenge()):
            names = {p["file"] for p in previous}
            current = [p for p in rows if p["file"] in names]
            counts = describe(spec, current)
            if len(names) == 17:
                self.assertEqual(counts["false alarms"], describe(spec, previous)["false alarms"])
                self.assertEqual(counts["release"], [8, 8])
            else:
                self.assertEqual(counts["release"], [0, 0])
                self.assertEqual(counts["false alarms"], [1, 4])
                self.assertEqual(counts["layup release"], [1, 1])
            for p in current:
                self.assertNotIn("flightReviewFrame", p)
                if "Release" in p["timesMS"]:
                    self.assertIn("Release", p["assisted"])
                if "separationEvidence" in p:
                    self.assertEqual(set(p["timesMS"]), {"Release"})
                    self.assertEqual(p["assisted"], ["Release"])
                    observed[p["file"]] = (p["separationEvidence"], round(p["timesMS"]["Release"] * 0.03))
        self.assertEqual(observed, {"blocked-a.mp4": ("opening", 29), "blocked-b.mp4": ("wristExit", 13),
                                    "traffic-a.mp4": ("opening", 39), "traffic-b.mp4": ("opening", 30)})

    def test_alternate_renders_do_not_inflate_independent_shot_count(self):
        _, variants = saved()
        before, after = [report(variants[k]) for k in ("first", "replay")]
        self.assertEqual(before["mirror"], {"navigation": 1, "none": 1})
        self.assertEqual(before["crop"], {"assisted": 1, "none": 1})
        self.assertEqual(after["mirror"], {"assisted": 1, "none": 1})
        self.assertEqual(after["crop"], {"assisted": 1, "none": 1})
        for group in (before, after):
            self.assertEqual(group["reverse"], {"none": 4})
            for variant in ("mirror", "crop"):
                self.assertEqual(group["pass-"+variant], {"false positive": 1})
        self.assertEqual(after["layup-mirror"], {"assisted": 1})
        self.assertEqual(after["layup-crop"], {"navigation": 1})

    def test_invalid_outputs_cannot_count_as_hits(self):
        _, variants = saved()
        rows = variants["replay"]
        for mutation in ({"assisted": []}, {"timesMS": {"Release": float("nan")}},
                         {"flightReviewFrame": 2}, {"modelFrames": 1}):
            broken = copy.deepcopy(rows)
            item = next(p for p in broken if "separationEvidence" in p)
            item.update(mutation)
            with self.assertRaises(ValueError):
                report(broken)
        with self.assertRaises(ValueError):
            report(rows + rows[:1])

    def test_unidentified_player_retains_navigation_without_shot_estimates(self):
        rows = frozen(DATA / "action-replay.json",
                      "4af4dc50c6e63b58e0662bf9e01a480b65c73b781005e6cea41d21f8405aa023")
        originals = {"traffic-a.mp4": 39, "traffic-b.mp4": 30, "blocked-a.mp4": 29, "blocked-b.mp4": 13}
        self.assertEqual(len(rows), 16)
        self.assertTrue(all(p["actionReview"] and not p["timesMS"] and not p["assisted"] for p in rows))
        self.assertEqual({p["file"]: p["flightReviewFrame"] for p in rows if p["file"] in originals}, originals)
        variants = [p for p in rows if p["file"] not in originals]
        result = report(variants)
        for variant in ("crop", "mirror"):
            for action in ("pass", "layup"):
                self.assertEqual(result[action + "-" + variant], {"navigation": 1})
            self.assertEqual(result[variant], {"navigation": 1, "none": 1})
        self.assertEqual(result["reverse"], {"none": 4})

    def test_action_review_rejects_hidden_markers_and_orphaned_evidence(self):
        _, variants = saved()
        rows = variants["replay"]
        item = next(p for p in rows if "separationEvidence" in p)
        item["actionReview"] = True
        with self.assertRaises(ValueError):
            report(rows)
        item.update(timesMS={}, assisted=[])
        with self.assertRaises(ValueError):
            report(rows)
        item["flightReviewFrame"] = 2
        report(rows)
        item["timesMS"]["Ball lift"] = 0
        with self.assertRaises(ValueError):
            report(rows)
