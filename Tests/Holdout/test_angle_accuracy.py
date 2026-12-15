import copy
import json
import unittest

from scripts.angle_accuracy import FIXTURES, describe, interior, score


class AngleAccuracyTests(unittest.TestCase):
    def setUp(self):
        self.results = json.loads((FIXTURES / "results.json").read_text())

    def test_independent_geometry(self):
        self.assertAlmostEqual(interior([0, 1], [0, 0], [1, 0]), 90)
        self.assertAlmostEqual(interior([1, 0], [0, 0], [-1, 0]), 180)
        self.assertIsNone(interior([1, 0], None, [0, 1]))
        with self.assertRaises(ValueError):
            interior([0, 1], [0, 1], [1, 0])

    def test_fixed_frames_with_missing_joints(self):
        rows = score(self.results)
        overall = describe(rows)
        self.assertEqual((overall["labeled"], overall["paired"]), (58, 46))
        self.assertEqual(overall["current"]["within_10"], 36)
        self.assertEqual(overall["raw"]["measured"], overall["current"]["measured"])
        self.assertLess(overall["current"]["paired_max"], overall["raw"]["paired_max"])
        check = describe([r for r in rows if r["group"] == "check"])
        self.assertEqual(check["current"]["measured"], 18)
        self.assertEqual(check["current"]["paired_mae"], 5.92)
        self.assertEqual(check["raw"]["paired_mae"], 5.89)

    def test_missing_estimate_cannot_be_a_hit(self):
        original = describe(score(self.results))
        del self.results["ind/gym-side"]["33"]["current"]["Elbow"]
        changed = describe(score(self.results))
        self.assertEqual(changed["labeled"], original["labeled"])
        self.assertEqual(changed["paired"], original["paired"]-1)
        self.assertEqual(changed["current"]["within_10"], original["current"]["within_10"]-1)

    def test_reject_malformed_and_incomplete_predictions(self):
        for bad in [None, True, -1, 181, float("nan"), float("inf")]:
            data = copy.deepcopy(self.results)
            data["ind/gym-side"]["33"]["current"]["Elbow"] = bad
            with self.assertRaises(ValueError):
                score(data)
        del self.results["v07/free-a"]["24"]
        with self.assertRaises(ValueError):
            score(self.results)
