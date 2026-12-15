import unittest

from scripts.human_review import BATCH, DATA, PLAYERS, REPLAY, REVIEW, frozen, score_review, shots


class HumanReviewTests(unittest.TestCase):
    def setUp(self):
        self.labels = {key: {"Ball lift": "unclear", "Release": "unclear"} for key in PLAYERS}
        self.review = dict(batch=BATCH, fps=30, complete=True, labels=self.labels)

    def test_missing_suggestion_counts_but_unclear_does_not(self):
        self.labels["red-a"]["Ball lift"] = 18
        self.labels["red-c"]["Ball lift"] = 15
        self.labels["red-d"]["Release"] = 39
        score = score_review(self.review)
        self.assertEqual(score["Ball lift"], dict(visible=2, within_two_frames=1,
                                                  errors_frames={"red-a": 2, "red-c": None}))
        self.assertEqual(score["Release"], dict(visible=1, within_two_frames=0,
                                                errors_frames={"red-d": -3}))

    def test_reject_mismatched_or_incomplete_exports(self):
        for field, value in [("batch", "other"), ("fps", 60), ("complete", False), ("labels", {})]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                score_review({**self.review, field: value})
        del self.labels["red-b"]["Release"]
        with self.assertRaises(ValueError):
            score_review(self.review)

    def test_frame_bounds_and_temporal_order(self):
        for shot in shots():
            row = self.labels[shot["id"]]
            row["Ball lift"] = 12
            for frame in [False, 15.5, -1, 11, 12, None, shot["count"]]:
                row["Release"] = frame
                with self.subTest(shot=shot["id"], frame=frame), self.assertRaises(ValueError):
                    score_review(self.review)
            row["Release"] = shot["count"] - 1
        self.assertEqual(score_review(self.review)["Release"]["visible"], 4)

    def test_second_review_against_frozen_estimates(self):
        review = frozen(DATA / "reviewer-0.9.8.json", REVIEW)
        score = score_review(review)
        self.assertEqual(score["Ball lift"], dict(visible=3, within_two_frames=2,
                                                  errors_frames={"red-a": 1, "red-b": 0, "red-c": None}))
        self.assertEqual(score["Release"], dict(visible=4, within_two_frames=4,
                                                errors_frames={"red-a": 0, "red-b": 2,
                                                               "red-c": 0, "red-d": 0}))

    def test_replay_against_second_labels_keeps_assistance_and_omits_obscured_lift(self):
        review = frozen(DATA / "reviewer-0.9.8.json", REVIEW)
        rows = frozen(DATA / "review-replay-0.9.8.json", REPLAY)
        for suffix in ("", "-wide", "-mirror", "-off"):
            with self.subTest(suffix=suffix):
                old = score_review(review, suffix=suffix)
                new = score_review(review, rows, suffix)
                self.assertEqual(new["Release"], old["Release"])
                self.assertEqual(new["Ball lift"]["visible"], 3)
                self.assertEqual(new["Ball lift"]["within_two_frames"], 2 if suffix == "-mirror" else 3)
                self.assertEqual(new["Ball lift"]["errors_frames"]["red-c"], None if suffix == "-mirror" else 0)
                for key in PLAYERS:
                    row = next(r for r in rows if r["file"] == key + suffix + ".mp4")
                    if key == "red-d":
                        self.assertNotIn("Ball lift", row["timesMS"])
                    for event in ["Ball lift", "Release"]:
                        if event in row["timesMS"]:
                            self.assertIn(event, row["assisted"])
        for row in rows:
            if row["file"] in ("walk.mp4", "run.mp4"):
                self.assertFalse({"Ball lift", "Release"}.intersection(row["timesMS"]))

    def test_reject_mismatched_predictions(self):
        rows = frozen(DATA / "review-replay-0.9.8.json", REPLAY)
        for invalid in [rows[1:], rows + [rows[0]], [{**rows[0], "frames": 1}] + rows[1:],
                        [{**rows[0], "timesMS": {"Ball lift": -1}}] + rows[1:]]:
            with self.assertRaises(ValueError):
                score_review(self.review, invalid)
