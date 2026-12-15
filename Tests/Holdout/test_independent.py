import json
import unittest

from scripts.holdout import VALIDATION, score
from scripts.independent import DATA, FIRST, PILOT, PRACTICE_FIRST, batches, check_sources, summarize
from scripts.quality import audit, frozen


class IndependentTests(unittest.TestCase):
    def setUp(self):
        self.spec = frozen(DATA / "pilot.json", PILOT)
        self.predictions = frozen(DATA / "first.json", FIRST)

    def test_first_report_is_reproducible(self):
        check_sources(self.spec)
        self.assertEqual(summarize(self.spec, self.predictions, "0.9.3 external pilot"),
                         (DATA / "Results.md").read_text())
        self.assertEqual(len(self.spec["cases"]), 12)
        self.assertEqual(sum(p["frames"] for p in self.predictions), 766)
        self.assertEqual(len(self.spec["sources"]), 3)

    def test_reject_renamed_development_video_and_duplicate_url(self):
        old = json.loads((VALIDATION / "manifest.json").read_text())
        prior = next(iter(old["sources"].values()))
        src = self.spec["sources"]["amb"]
        src["url"] = self.spec["sources"]["cg"]["url"]
        with self.assertRaises(ValueError):
            check_sources(self.spec)
        src["url"] = "https://upload.wikimedia.org/wikipedia/commons/renamed.webm"
        src["sha256"] = prior["sha256"]
        with self.assertRaises(ValueError):
            check_sources(self.spec)

    def test_unlabeled_and_missing_events_are_different(self):
        rows = score(self.spec, self.predictions)
        self.assertNotIn(("warm-1", "Release"), rows)
        self.assertEqual(rows["warm-2", "Release"][0], "miss")
        self.assertEqual(rows["outdoor", "Release"][0], "within")
        self.assertIn("Release", self.predictions[0]["assisted"])
        metrics = audit(self.spec, self.spec["points"], self.predictions)["metrics"]
        self.assertEqual(metrics["Release"], [1, 5])
        self.assertEqual(metrics["Ball lift"], [1, 5])
        self.assertEqual(metrics["Ball"], [5, 28])
        self.assertEqual(metrics["Controls with pose"], [3, 4])
        self.assertEqual(metrics["False alarms"], [0, 4])

    def test_reject_missing_model_frames_and_points(self):
        for key in ("modelFrames", "locations"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                broken = dict(self.predictions[0])
                broken[key] = 0 if key == "modelFrames" else []
                summarize(self.spec, [broken] + self.predictions[1:], "test")

    def test_practice_and_combined_first_pass(self):
        first, second = batches()
        predictions = frozen(DATA / "practice-first.json", PRACTICE_FIRST)
        self.assertEqual(summarize(second, predictions, "0.9.3 practice"),
                         (DATA / "Practice.md").read_text())
        spec = dict(first, cases=first["cases"] + second["cases"],
                    points={**first["points"], **second["points"]})
        clips = self.predictions + predictions
        self.assertEqual(sum(p["frames"] for p in clips), 1150)
        metrics = audit(spec, spec["points"], clips)["metrics"]
        self.assertEqual(metrics["Ball"], [10, 44])
        self.assertEqual(metrics["Shoulder"], [27, 44])
        self.assertEqual(metrics["Release"], [1, 8])
        self.assertEqual(metrics["Ball lift"], [1, 7])
        self.assertEqual(metrics["Controls with pose"], [3, 5])
        self.assertEqual(metrics["False alarms"], [0, 5])

    def test_association_replay_retains_first_pass_hits(self):
        from scripts.association import losses, records
        spec, first, saved = records()
        self.assertEqual(losses(spec, first, saved), [])
        result = audit(spec, spec["points"], saved)
        self.assertEqual(result["metrics"]["Ball"], [24, 44])
        self.assertEqual(result["metrics"]["Shoulder"], [29, 44])
        self.assertEqual(result["metrics"]["Ball lift"], [5, 7])
        self.assertEqual(result["metrics"]["Release"], [3, 8])
        self.assertEqual(result["metrics"]["False alarms"], [0, 5])
        self.assertEqual(result["metrics"]["Controls with pose"], [3, 5])
        self.assertEqual(result["locations"]["gym-side"]["ball"], "+++++++-")
        self.assertEqual(result["locations"]["warm-5"]["ball"], "++++++")
        for p in saved:
            anchors = {"Ball lift", "Release"}.intersection(p["timesMS"])
            self.assertTrue(anchors.issubset(p["assisted"]))
            if p["file"] == "gym-side.mp4":
                self.assertEqual(anchors, {"Ball lift"})

    def test_replay_guard_rejects_new_misses_and_unconfirmed_events(self):
        import copy
        from scripts.association import losses, records
        spec, _, saved = records()
        replay = copy.deepcopy(saved)
        clips = {p["file"]: p for p in replay}
        clips["gym-side.mp4"]["locations"][spec["points"]["gym-side"]["first"]].pop("ball")
        clips["gym-front.mp4"]["assisted"] = []
        clips["warm-5.mp4"]["timesMS"].pop("Release")
        clips["chest-pass.mp4"]["timesMS"]["Release"] = 500
        issues = losses(spec, saved, replay)
        self.assertIn(("gym-side", "ball"), issues)
        self.assertIn(("gym-front.mp4", "missing review flag for Release"), issues)
        self.assertIn(("warm-5", "Release"), issues)
        self.assertIn(("chest-pass", "Release"), issues)
