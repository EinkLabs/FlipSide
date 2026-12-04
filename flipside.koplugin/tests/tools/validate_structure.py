#!/usr/bin/env python3
"""Developer-only gate. Static checks do not establish runtime compatibility."""
import argparse, hashlib, json, re, shutil, subprocess, sys, zipfile
from pathlib import Path, PurePosixPath
from collections import Counter

DOC = 'docs/architecture/'
STRUCT = DOC + 'STRUCTURE.json'
BASE = DOC + 'BASELINE.json'
# Stage 1 evidence anchor; changing this requires independently reviewed authorization.
BASE_SHA = '1f54b451b8710abb729af97eb4abc68347e5f6bcca0c286ad3b6681a105dd05c'
FINAL_ROOT = {'main.lua','_meta.lua','README.md','COPYING','NOTICE.txt','AGENTS.md','ai','lib','assets','docs','tests'}
IMPORT = re.compile(r'''(?:\brequire\s*\(?\s*|\bpcall\s*\(\s*require\s*,\s*)["']([^"']+)["']''')
def digest(b): return hashlib.sha256(b).hexdigest()
def safe(p):
    return isinstance(p,str) and p and '\\' not in p and not p.startswith('/') and all(x not in ('','.','..') for x in p.split('/'))
def directory(root):
    if not root.is_dir(): raise ValueError('plugin root is not a directory')
    out={}
    for p in root.rglob('*'):
        if p.is_symlink(): raise ValueError('symlink forbidden: '+str(p))
        if p.is_file(): out[p.relative_to(root).as_posix()]=p.read_bytes()
    return out

def archive(path):
    with zipfile.ZipFile(path) as z:
        out={}
        for i in z.infolist():
            n=i.filename.rstrip('/')
            if not safe(n) or not (n=='flipside.koplugin' or n.startswith('flipside.koplugin/')): raise ValueError('invalid ZIP path: '+n)
            if (i.external_attr >> 16) & 0o170000 == 0o120000: raise ValueError('ZIP symlink: '+n)
            if i.is_dir(): continue
            p=n.split('/',1)[1]
            if p in out: raise ValueError('duplicate ZIP path: '+p)
            out[p]=z.read(i)
        return out

def check(files):
    errors=[]
    s=json.loads(files[STRUCT]); b=json.loads(files[BASE]); paths=set(files)
    if digest(files[BASE])!=BASE_SHA: errors.append('immutable baseline hash mismatch')
    expected=s['expected_files']
    if len(expected)!=len(set(expected)) or any(not safe(p) for p in expected): errors.append('invalid manifest paths')
    for p in sorted(set(expected)-paths): errors.append('missing file: '+p)
    for p in sorted(paths-set(expected)): errors.append('untracked file: '+p)
    roots={p.split('/')[0] for p in paths}
    legacy=set(s['legacy_root_exceptions']); original_roots=set(b['root_items'])
    if legacy-FINAL_ROOT-original_roots: errors.append('new legacy root exemption')
    if s['stage']>=11 and legacy: errors.append('legacy root exemptions remain at final stage')
    for p in sorted(roots-FINAL_ROOT-legacy): errors.append('forbidden root entry: '+p)
    original={r['path']:r for r in b['files']}
    mapping=s['baseline_mapping']
    if set(mapping)!=set(original): errors.append('baseline mapping incomplete or extra entries')
    targets=[]
    for p,r in original.items():
        entry=mapping.get(p,{})
        q=entry.get('path'); status=entry.get('status')
        if status=='removed':
            if not entry.get('reason') or q is not None: errors.append('invalid removal declaration: '+p)
            if s['stage']<=2: errors.append('removal forbidden during governance: '+p)
            continue
        if not safe(q) or q not in files: errors.append('baseline file not accounted for: '+p); continue
        targets.append(q)
        if status not in ('unchanged','moved','edited','move_edit'): errors.append('invalid baseline status: '+p)
        if status in ('unchanged','edited') and p!=q or status in ('moved','move_edit') and p==q: errors.append('baseline status/path mismatch: '+p)
        if status in ('unchanged','moved') and digest(files[q])!=r['sha256']: errors.append('protected baseline file changed: '+p)
        if status!='unchanged' and not entry.get('reason'): errors.append('missing baseline change rationale: '+p)
        if s['stage']<=2 and status!='unchanged': errors.append('original change forbidden during governance: '+p)
    if len(targets)!=len(set(targets)): errors.append('multiple baseline files mapped to same target')
    modules=s['modules']; production={p for p in paths if p.endswith('.lua') and not p.startswith(('ai/tests/','tests/')) and p not in ('main.lua','_meta.lua')}
    if set(modules.values())!=production: errors.append('production module inventory mismatch')
    duplicates=Counter(PurePosixPath(p).name for p in production)
    for n,c in duplicates.items():
        if c>1: errors.append('duplicate production module basename: '+n)
    for alias,p in modules.items():
        if p not in production: errors.append('module alias target missing: '+alias)
    for p in sorted(production|({'main.lua','_meta.lua'} & paths)):
        for name in IMPORT.findall(files[p].decode('utf-8')):
            normalized=name.replace('/','.')
            if (normalized.startswith('flipside_') or normalized.startswith(('lib.cards.','lib.ui.','lib.sync.','lib.core.','lib.review.','lib.dictionary.','lib.database.','lib.statistics.','lib.diagnostics.','ai.'))) and normalized not in modules:
                errors.append('unresolved literal internal import: '+p+' -> '+name)
    # Ownership check applies to added/moved production files, not temporary baseline locations.
    legacy_paths={p for p,e in mapping.items() if e.get('path')==p and e.get('status') in ('unchanged','edited') and s['stage']<11}
    owners=tuple(x+'/' for x in s['target_module_directories'])
    for p in sorted(production-legacy_paths):
        if not p.startswith(owners): errors.append('production module outside owned directories: '+p)
    return errors

def compare(files,old,plan):
    errors=[]; used_old=set(); used_new=set()
    for a in plan['actions']:
        typ=a['action']; p=a['path']; q=a.get('to',p)
        if not safe(p) or not safe(q) or not a.get('reason') or typ not in ('edit','move','move_edit','add','remove'):
            errors.append('invalid plan action: '+str(a)); continue
        if typ in ('move','move_edit') and p==q or typ not in ('move','move_edit') and p!=q: errors.append('invalid action paths: '+p); continue
        if typ!='add':
            if p in used_old or p not in old: errors.append('invalid/repeated original path: '+p)
            used_old.add(p)
        if typ!='remove':
            if q in used_new or q not in files: errors.append('invalid/repeated destination: '+q)
            used_new.add(q)
        if typ=='add' and p in old or typ=='remove' and p in files or typ in ('move','move_edit') and (p in files or q in old): errors.append('action conflicts with file presence: '+p)
        if typ=='move' and p in old and q in files and old[p]!=files[q]: errors.append('move content changed: '+p)
        if typ in ('edit','move_edit') and p in old and q in files and old[p]==files[q]: errors.append('declared edit has no content change: '+p)
    for p in sorted((set(old)|set(files))-(used_old|used_new)):
        if old.get(p)!=files.get(p): errors.append('undeclared change: '+p)
    if BASE in old and old[BASE]!=files.get(BASE): errors.append('baseline evidence changed')
    if STRUCT in old:
        a=json.loads(old[STRUCT]); b=json.loads(files[STRUCT]);
        if set(b['legacy_root_exceptions'])-set(a['legacy_root_exceptions']): errors.append('legacy root exemptions grew')
        if b['stage']<a['stage']: errors.append('architecture stage moved backwards')
    return errors

def main():
    parser=argparse.ArgumentParser(); parser.add_argument('root',type=Path); parser.add_argument('--reference',type=Path); parser.add_argument('--plan',type=Path); args=parser.parse_args()
    try:
        root=args.root.resolve(); files=directory(root); errors=check(files)
        if bool(args.reference)!=bool(args.plan): raise ValueError('--reference and --plan must be used together')
        if args.reference: errors+=compare(files,archive(args.reference),json.loads(args.plan.read_text()))
        if errors:
            print('\n'.join(errors),file=sys.stderr); return 1
        lua=next((p for name in ('texlua','luajit','lua') if (p:=shutil.which(name))),None)
        if not lua: raise ValueError('Lua interpreter unavailable; syntax validation not performed')
        sources=sorted(p for p in files if p.endswith('.lua'))
        proc=subprocess.run([lua,'tests/tools/validate_structure.lua',*sources],cwd=root,timeout=60)
        if proc.returncode: return 1
        print(f'PASS structure: {len(files)} files, {len({p.split("/")[0] for p in files})} root entries, {len(json.loads(files[STRUCT])["modules"])} module names')
        if args.reference: print('PASS independent reference + declared change comparison')
        else: print('NOTE: no independent reference comparison requested')
        return 0
    except (ValueError,KeyError,TypeError,OSError,zipfile.BadZipFile,subprocess.TimeoutExpired) as exc:
        print('FAIL: '+str(exc),file=sys.stderr); return 1
if __name__=='__main__': sys.exit(main())
