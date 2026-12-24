"""One real export exercises both sides of the feature contract."""
import json
import subprocess
import unittest
import check_mac
import guide_features
import sidecar


class FeatureTests(unittest.TestCase):
    def setUp(self):
        fixture = check_mac.MacTests()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        self.root, self.book = fixture.root, fixture.book
        spec = fixture.compile()
        spec['start'] = self.book.blocks[0].xp
        spec['edits'] = dict(sha256=self.book.id, moments=[
            dict(id='p1', name='Вера', kind='event', text='На перроне ждёт поезд.', block='1:1')])
        self.data = sidecar.pack(self.book, spec)
        self.source = self.root / 'test.go7.json'
        self.out = self.root / 'output'

    def test_contract(self):
        g = self.data
        self.assertEqual(g['version'], 1)
        self.assertEqual(g['generator_version'], guide_features.VERSION)
        self.assertEqual(sorted(set(g['features'])), g['features'])
        self.assertTrue({'characters','strict_spoilers','identity','early_cards','incremental_history',
                         'mentions','mention_context','recaps'}.issubset(g['features']), g['features'])
        self.assertNotIn('world', g['features'])
        self.source.write_text(json.dumps(g, ensure_ascii=False))
        subprocess.run(['luajit','tests/catalog.lua',self.root], check=True)

    def test_world_introductions(self):
        self.data['steps'][-1]['world'] = [dict(id="w1"),dict(id="w2")]
        self.data['introductions']['w1'] = False
        self.assertNotIn('world_introductions', guide_features.features(self.data))
        self.data['introductions']['w2'] = True
        self.assertIn('world_introductions', guide_features.features(self.data))

    def test_upgrade(self):
        for k in guide_features.FIELDS:
            del self.data[k]
        del self.data['mentions']
        self.source.write_text(json.dumps(self.data))
        old = self.source.read_bytes()
        sidecar.reindex(self.book, self.source, self.out, metadata_only=True)
        path = sidecar.guide_path(self.book, self.out)
        self.assertIn(self.book.id.encode(), path.read_bytes()[:512])
        data = json.loads(path.read_bytes())
        self.assertNotIn('mentions', data['features'])
        self.assertEqual({k:v for k,v in data.items() if k not in guide_features.FIELDS}, self.data)
        self.assertEqual(old, self.source.read_bytes())
        sidecar.reindex(self.book, self.source, self.out)
        self.assertIn('mention_context', json.loads(path.read_bytes())['features'])
        with self.assertRaises(ValueError):
            sidecar.reindex(self.book, self.source, self.out, metadata_only=True)
        self.source.write_text(json.dumps(dict(self.data, sha256='0'*64)))
        with self.assertRaises(ValueError):
            sidecar.reindex(self.book, self.source, self.out, metadata_only=True)


if __name__ == '__main__':
    unittest.main()
