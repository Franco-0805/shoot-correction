import json
import unittest
from scripts.holdout import DATA, MANIFEST, regressions, score, validate


class HoldoutTests(unittest.TestCase):
    def setUp(self):
        self.spec = json.loads(MANIFEST.read_text())
        self.predictions = json.loads((DATA / 'initial.json').read_text())

    def test_boundary_miss_and_unknown(self):
        p = self.predictions[0]
        p['timesMS'] = {'Release': 41*1000/30, 'Landing': 49*1000/30, 'Dip starts': 0}
        p['wristFrames'] = [22, 39]
        rows = score(self.spec, self.predictions[::-1])
        self.assertEqual(rows['three-a', 'Release'][0], 'within')
        self.assertEqual(rows['three-a', 'Landing'][0], 'outside')
        self.assertEqual(rows['three-a', 'Ball lift'][0], 'miss')
        self.assertNotIn(('three-a', 'Dip starts'), rows)
        self.assertNotIn(('free-b', 'Ball lift'), rows)

    def test_regressions_per_clip(self):
        before = score(self.spec, self.predictions)
        self.predictions[4]['timesMS'] = {}
        self.predictions[6]['timesMS'] = {'Release': 200}
        changes = regressions(before, score(self.spec, self.predictions))
        self.assertCountEqual(changes, [('free-b', 'Release'), ('dribble', 'Release')])

    def test_complete_coverage(self):
        self.predictions[1]['modelFrames'] -= 1
        with self.assertRaises(ValueError):
            score(self.spec, self.predictions)
        self.predictions[1] = self.predictions[0]
        with self.assertRaises(ValueError):
            score(self.spec, self.predictions)

    def test_source_isolation(self):
        validate(self.spec)
        self.spec['cases'][1]['start'] = self.spec['cases'][0]['end'] - 1
        with self.assertRaises(ValueError):
            validate(self.spec)

    def test_exclude_development_source(self):
        self.spec['sources']['fr']['sha256'] = 'a3fe6000b8dcfe1a5dfbe2a90d497eb4503542f24e3df00327101e48c5ffc558'
        with self.assertRaises(ValueError):
            validate(self.spec)
