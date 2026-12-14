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

    def test_current_replay_guards_recovered_shots(self):
        previous = score(self.spec, json.loads((DATA / 'replay.json').read_text()))
        replay = json.loads((DATA.parent / 'Training/regression.json').read_text())
        current = score(self.spec, replay)
        self.assertEqual(regressions(previous, current), [])
        for shot in ('three-a', 'three-b', 'three-c'):
            self.assertEqual(current[shot, 'Release'][0], 'within')
        self.assertEqual(current['three-c', 'Ball lift'][0], 'outside')
        self.assertIn(('three-a', 'Release'), regressions(current, previous))

    def test_solo_views_are_scored_separately(self):
        folder = DATA.parent / 'Training'
        spec = json.loads((folder / 'manifest.json').read_text())
        replay = json.loads((folder / 'solo.json').read_text())
        validate(spec)
        for suffix, lift in [('', 'outside'), ('-wide', 'within')]:
            for c in spec['cases']:
                c['id'] += suffix
            subset = [p for p in replay if p['file'].endswith('-wide.mp4') == bool(suffix)]
            rows = score(spec, subset)
            self.assertEqual(rows['layup'+suffix, 'Ball lift'][0], lift)
            self.assertTrue(all(rows[c['id'], 'Release'][0] == 'within' for c in spec['cases']))
