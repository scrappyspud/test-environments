#!/usr/bin/env python3
# Game files as a dump (folders, not NSPs): gathers the exefs/romfs trees found in the unpacked downloads into one neutral
# folder in the layout upstream's scripts/pack_dump.py reads:  <out>/base/{exefs,romfs}  and  <out>/updates/<version>/{exefs,romfs}
# A tree is an update when it sits under updates/<number>/ (as a dump is usually laid out); otherwise it is the base.
# Prints counts and version numbers only, never folder or file names (the build log is public).
# Usage: dump.py <out folder> <unpacked download folder>...   exit 0 with the out folder made, 3 when no dump was found, 1 on a conflict
import shutil, sys
from pathlib import Path

out, srcs = Path(sys.argv[1]), [Path(a) for a in sys.argv[2:]]
found = []
for s in srcs:
    for npdm in sorted(s.rglob('main.npdm'), key=lambda p: len(p.parts)):
        ex = npdm.parent
        if ex.name.lower() != 'exefs': continue
        ver_dir = ex.parent
        if any(ver_dir == f or ver_dir.is_relative_to(f) for f, _ in found): continue
        up = ver_dir.parent
        if up.name.lower() == 'updates' and ver_dir.name.isdigit(): found.append((ver_dir, ('updates', ver_dir.name)))
        else: found.append((ver_dir, ('base',)))

if not found:
    print('no dump folders (exefs/main.npdm) in the downloads'); sys.exit(3)
if sum(1 for _, k in found if k == ('base',)) > 1:
    print('more than one base game in the downloads'); sys.exit(1)
out.mkdir(parents=True, exist_ok=True)
for src, key in found:
    dst = out.joinpath(*key)
    if dst.exists(): print('the same update twice in the downloads'); sys.exit(1)
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(str(src), str(dst))
    has_romfs = (dst / 'romfs').is_dir()
    print(f"dump: {'/'.join(key)} (exefs{', romfs' if has_romfs else ''})")
