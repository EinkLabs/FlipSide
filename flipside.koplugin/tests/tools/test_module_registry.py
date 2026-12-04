#!/usr/bin/env python3
"""Check runtime mapping against governance inventory; does not execute plugin."""
import json,re
from pathlib import Path
root=Path(__file__).resolve().parents[2]
manifest=json.loads((root/'docs/architecture/STRUCTURE.json').read_text())
text=(root/'lib/core/flipside_loader.lua').read_text()
pairs=re.findall(r'^    \["([^"]+)"\] = "([^"]+)",$',text,re.M)
assert len(dict(pairs))==len(pairs), 'duplicate canonical key'
assert dict(pairs)==manifest['modules'], 'runtime registry diverges from manifest'
assert len(set(dict(pairs).values()))==len(pairs), 'duplicate canonical target'
assert all((root/p).is_file() for _,p in pairs), 'missing module target'
print(f'PASS registry: {len(pairs)} canonical names and targets')
