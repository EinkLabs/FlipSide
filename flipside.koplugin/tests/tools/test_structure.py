#!/usr/bin/env python3
import sys
sys.dont_write_bytecode=True
import copy,json,unittest
from pathlib import Path
import validate_structure as v
ROOT=Path(__file__).resolve().parents[2]
class Gate(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.f=v.directory(ROOT)
    def mutate(self, fn, expected):
        f=dict(self.f); fn(f); self.assertTrue(any(expected in x for x in v.check(f)),v.check(f))
    def test_valid(self): self.assertEqual(v.check(self.f),[])
    def test_extra_root(self): self.mutate(lambda f:f.update({'stray.lua':b'return 1'}),'forbidden root entry')
    def test_missing(self): self.mutate(lambda f:f.pop('main.lua'),'missing file')
    def test_protected(self):
        # _meta.lua is an authorized edited baseline entry in 2.0.0.
        # COPYING is still protected; exercise the same immutable-file rule.
        self.assertEqual(json.loads(self.f[v.STRUCT])['baseline_mapping']['COPYING']['status'],'unchanged')
        self.mutate(lambda f:f.update({'COPYING':f['COPYING']+b'\n-- edit'}),'protected baseline file changed')
    def test_baseline(self): self.mutate(lambda f:f.update({v.BASE:f[v.BASE]+b' '}),'immutable baseline hash mismatch')
    def test_import(self): self.mutate(lambda f:f.update({'main.lua':f['main.lua']+b'\nrequire("flipside_nonexistent")'}),'unresolved literal internal import')
    def test_duplicate(self): self.mutate(lambda f:f.update({'lib/review/flipside_engine.lua':b'return {}'}),'duplicate production module basename')
    def test_wrong_directory(self): self.mutate(lambda f:f.update({'assets/new.lua':b'return {}'}),'production module outside owned directories')
    def test_compare_extra(self): self.assertIn('undeclared change: AGENTS.md',v.compare({**self.f,'AGENTS.md':b'changed'},self.f,{'actions':[]}))
    def test_compare_approved_edit(self): self.assertEqual(v.compare({**self.f,'AGENTS.md':b'changed'},self.f,{'actions':[{'action':'edit','path':'AGENTS.md','reason':'test'}]}),[])
    def test_compare_move_edit(self):
        old={'a.lua':b'a'}; new={'b.lua':b'b'}; plan={'actions':[{'action':'move','path':'a.lua','to':'b.lua','reason':'test'}]}; self.assertIn('move content changed: a.lua',v.compare(new,old,plan))
if __name__=='__main__': unittest.main(verbosity=2)
