import hashlib
import io
import json
import os
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from test_launcher import module as u


def make_folder(root, name, extra='', version='1.0'):
    p = root / name
    p.mkdir(parents=True)
    (p / (name + '.toc')).write_text(
        f'## Interface: 16001\n## Version: {version}\n## Author: Test\n' + extra,
        encoding='utf-8')
    (p / 'local.lua').write_text('-- abc', encoding='utf-8')
    return p


class PlayerAddons(unittest.TestCase):
    def test_scans_unknown_player_folders_and_keeps_local(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            make_folder(root, '!Mon Addon', '## X-GitHub: testorg/project')
            make_folder(root, 'AddonMaison')
            make_folder(root, 'Blizzard_Test')
            records, refs, errors, grouped = u.discover(root, 16001, {})
            self.assertEqual(set(records), {'!Mon Addon', 'AddonMaison'})
            self.assertEqual(refs['!Mon Addon'], [('github', 'testorg/project')])
            self.assertEqual(refs['AddonMaison'], [])
            self.assertFalse(errors or grouped)

    def test_four_declared_sources(self):
        t = ('## X-GitHub-Repo: Team/Addon\n## X-Curse-Project-ID: 12345\n'
             '## X-Wago-ID: abcd1234\n## X-WoWI-ID: 321\n')
        self.assertEqual(set(u.declared(t)), {('github','team/addon'), ('curse','12345'),
                                             ('wago','abcd1234'), ('wowi','321')})

    def test_conflicting_github_repositories(self):
        with self.assertRaises(ValueError):
            u.declared('## X-GitHub: org/one\n## X-Source: https://github.com/org/two\n')

    def test_custom_source_in_priority(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            make_folder(root, 'NewProject', '## X-Curse-Project-ID: 321\n')
            mapping = root/'map.json'
            mapping.write_text('{"NewProject":"github:Owner/Fork"}')
            self.assertEqual(u.discover(root, 16001, u.options(mapping))[1]['NewProject'],
                             [('github','owner/fork')])

    def test_ambiguous_folder_is_never_downloaded(self):
        with patch.object(u, 'catalogue', return_value={'new': {('curse','1'),('curse','2')}}), \
             patch.object(u, 'acquire') as acquire, self.assertRaisesRegex(ValueError, 'ambigu'):
            u.prove(Path('New'), '1.0', '1.60.1', 16001, Path('.'))
        acquire.assert_not_called()

    def test_catalogue_proof_compares_all_local_code(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            folder = make_folder(root, 'New')
            zip_path = root / 'published.zip'
            with zipfile.ZipFile(zip_path, 'w') as z:
                for p in folder.iterdir():
                    z.write(p, 'New/'+p.name)
            with zipfile.ZipFile(zip_path) as z:
                self.assertTrue(u.identical_code(z, folder))
                (folder/'local.lua').write_text('-- xyz')
                self.assertFalse(u.identical_code(z, folder))

    def test_latest_across_sources_and_interface(self):
        with tempfile.TemporaryDirectory() as t:
            base = Path(t)
            local = make_folder(base, 'New')
            asset = base/'release.zip'
            with zipfile.ZipFile(asset,'w') as z:
                z.writestr('New/New.toc', '## Version: 2.0\n## Interface: 16001\n## Author: Test')
            def latest(k, ref, game):
                return ('new.zip','url',None,None,'2.0' if ref[0]=='github' else '1.0')
            refs = [('curse','1'),('github','org/new')]
            with patch.object(u,'acquire',return_value=asset), patch.object(u,'latest',side_effect=latest):
                ret = u.inspect_one('New',u.manifest(local,16001),refs,base,'1.60.1',16001,base)
                self.assertEqual(ret[:3], ('update','2.0',('github','org/new')))
                with zipfile.ZipFile(asset,'w') as z:
                    z.writestr('New/New.toc', '## Version: 2.0\n## Interface: 120200\n')
                self.assertEqual(u.inspect_one('New',u.manifest(local,16001),refs,base,'1.60.1',16001,base)[0],'current')

    def test_wowi_validates_project_and_url(self):
        data=[dict(UID='321', UIPending=0, UIDownload='https://cdn.wowinterface.com/downloads/getfile.php?id=321',
                   UIFileName='New-v2.zip', UIVersion='2.0')]
        with patch.object(u,'metadata',return_value=data):
            self.assertEqual(u.latest('New',('wowi','321'),'1.60.1')[-1],'2.0')
            with self.assertRaises(ValueError):
                u.latest('New',('wowi','322'),'1.60.1')

    def test_wago_forever_stable(self):
        data={'id':'abcd1234','recent_release':{'stable':{'stability':'stable','label':'2.0',
              'download_link':'https://addons.wago.io/download/test'}}}
        class Opener:
            def open(self, request, timeout):
                self.request=request
                return io.BytesIO(json.dumps(data).encode())
        op=Opener()
        u.wago_release.cache_clear()
        with patch.dict(os.environ, {'WAGO_API_TOKEN':'test'}), patch.object(u,'build_opener',return_value=op):
            self.assertEqual(u.latest('New',('wago','abcd1234'),'1.60.1')[-1],'2.0')
        self.assertIn('game_version=forever',op.request.full_url)
        u.wago_release.cache_clear()

    def test_github_refuses_multiple_forever_archives(self):
        assets=[{'name':f'{name}-Forever.zip'} for name in ('One','Two')]
        with patch.object(u,'metadata',return_value=dict(draft=False,prerelease=False,assets=assets)):
            with self.assertRaisesRegex(ValueError,'ambigu'):
                u.latest('New',('github','owner/project'),'1.60.1')
