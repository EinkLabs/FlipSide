#!/usr/bin/env python3
"""Run host regressions in isolated copies and compare immutable baseline."""
import argparse, hashlib, json, os, shutil, subprocess, tempfile, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
BASELINE_TESTS_SHA = 'cbf29f3e771789007341d6c9a064efd431626dbde7611ee7b020207ef9015d5f'

# Explicitly resolved historical failure; preserve immutable baseline evidence.
RESOLVED_BASELINE_FAILURES = frozenset({"ai/tests/floating_review_menu.lua"})

def execute(lua, path, baseline, timeout):
    start = time.monotonic()
    with tempfile.TemporaryDirectory(prefix='flipside-regression-') as tmp:
        work = Path(tmp)
        root = work / 'koreader/plugins/flipside.koplugin'
        shutil.copytree(ROOT, root)
        home, temp = work / 'home', work / 'tmp'
        home.mkdir(); temp.mkdir()
        env = dict(os.environ, HOME=str(home), TMPDIR=str(temp), TMP=str(temp), TEMP=str(temp))
        try:
            p = subprocess.run([lua, 'tests/tools/regression_bootstrap.lua', path], cwd=root, env=env, capture_output=True, text=True, timeout=timeout)
            out, code = p.stdout + p.stderr, p.returncode
            status = 'pass' if code == 0 else 'fail'
        except subprocess.TimeoutExpired as exc:
            out, code, status = str(exc), None, 'timeout'
    expected = baseline['status'] if baseline and baseline['test'] not in RESOLVED_BASELINE_FAILURES else 'pass'
    matches = status == expected
    if expected == 'fail':
        matches = matches and code == baseline['exit_code'] and out.replace(path, baseline['test']).strip() == baseline['output'].strip()
    return dict(test=path, baseline_test=baseline['test'] if baseline else None, status=status, expected=expected, matches=matches, exit_code=code, seconds=round(time.monotonic()-start, 3), output=out)

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--jobs', type=int, default=2)
    ap.add_argument('--timeout', type=int, default=90)
    ap.add_argument('--report', type=Path, help='Optional JSON report outside plugin tree')
    args = ap.parse_args()
    if args.jobs < 1 or args.timeout < 1: ap.error('positive jobs and timeout required')
    if args.report and args.report.resolve().is_relative_to(ROOT): ap.error('report must be outside plugin tree')
    lua = shutil.which('texlua')
    if not lua: ap.error('texlua required by these host test fixtures')
    docs = ROOT / 'docs/architecture'
    data = (docs/'BASELINE-TESTS.json').read_bytes()
    if hashlib.sha256(data).hexdigest() != BASELINE_TESTS_SHA: ap.error('immutable baseline test evidence changed')
    mapping = json.loads((docs/'STRUCTURE.json').read_text())['baseline_mapping']
    pending = {}
    for test in json.loads(data)['tests']:
        path = mapping[test['test']]['path']
        if not path or not path.startswith('tests/regression/') or not (ROOT/path).is_file() or path in pending: ap.error('invalid or missing mapped test: '+test['test'])
        pending[path] = test
    for f in (ROOT/'tests/regression').rglob('*.lua'):
        pending.setdefault(f.relative_to(ROOT).as_posix(), None)
    results = []
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        for item in pool.map(lambda pair: execute(lua, *pair, args.timeout), sorted(pending.items())):
            results.append(item)
            label = 'KNOWN FAIL' if item['matches'] and item['status']=='fail' else 'PASS' if item['matches'] else 'REGRESSION'
            print(label, item['test'], flush=True)
            if not item['matches']: print(item['output'], flush=True)
    summary = {k: sum(x['status']==k for x in results) for k in ('pass','fail','timeout')}
    summary['unexpected'] = sum(not x['matches'] for x in results)
    print(json.dumps(summary), flush=True)
    if args.report: args.report.write_text(json.dumps(dict(summary=summary,tests=results),indent=2)+'\n')
    return int(bool(summary['unexpected']))
if __name__ == '__main__': raise SystemExit(main())
