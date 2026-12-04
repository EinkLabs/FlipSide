#!/usr/bin/env python3
"""Compile every Lua file with LuaJIT, or explicitly request a static proxy.

Native compilation is the release gate; the TexLua listing checks the known
upvalue regression but cannot certify all LuaJIT language/runtime behavior.
"""
import argparse
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIMIT = 60


def static_check(compiler, files):
    maximum = (0, '', '')
    errors = []
    for path in files:
        proc = subprocess.run([compiler, '-p', '-l', '-l', path], cwd=ROOT,
                              capture_output=True, text=True)
        if proc.returncode:
            errors.append(f'{path}: {proc.stderr.strip()}')
            continue
        # -l -l lists each function prototype and names its captured variables.
        # _ENV is a Lua 5.2+ environment capture; LuaJIT 5.1 does not need it.
        lines = proc.stdout.splitlines()
        prototype = None
        seen = 0
        for i, line in enumerate(lines):
            if line.startswith(('main <', 'function <')):
                prototype = line.split('>')[0] + '>'
            match = re.match(r'^upvalues \((\d+)\) for ', line)
            if not match:
                continue
            seen += 1
            n = int(match[1])
            captures = [row.split() for row in lines[i+1:i+1+n]]
            if len(captures) != n or any(len(row) < 4 or row[0] != str(j)
                                           for j, row in enumerate(captures)):
                errors.append(f'{path}: cannot parse upvalue listing for {prototype}')
                continue
            count = sum(row[1] != '_ENV' for row in captures)
            if count > maximum[0]:
                maximum = count, path, prototype
            if count > LIMIT:
                errors.append(f'{path}: {prototype}: {count} upvalues > {LIMIT}')
        if not seen:
            errors.append(f'{path}: compiler produced no prototype listings')
    for error in errors:
        print('FAIL', error)
    print(f'Static proxy: {len(files)} Lua files; max {maximum[0]} upvalues: {maximum[2]}')
    print('Static proxy only; native LuaJIT compilation and device tests still required.')
    return int(bool(errors))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--static-only', action='store_true', help='Explicitly use TexLua instead of native LuaJIT')
    args = parser.parse_args()
    files = sorted(p.relative_to(ROOT).as_posix() for p in ROOT.rglob('*.lua'))
    if args.static_only:
        compiler = shutil.which('texluac')
        if not compiler:
            parser.error('texluac unavailable')
        return static_check(compiler, files)
    compiler = shutil.which('luajit')
    if not compiler:
        parser.error('LuaJIT unavailable; native gate cannot pass. Use --static-only for a limited check.')
    proc = subprocess.run([compiler, '-e', 'assert(jit and jit.version); local n=0; local failed=0; for path in io.lines() do local f,e=loadfile(path); if not f then io.stderr:write(path, ": ", tostring(e), "\\n"); failed=failed+1 end; n=n+1 end; print(jit.version, n, "files", failed, "failures"); if failed>0 then os.exit(1) end'], cwd=ROOT, input='\n'.join(files)+'\n', text=True)
    return proc.returncode


if __name__ == '__main__':
    raise SystemExit(main())
