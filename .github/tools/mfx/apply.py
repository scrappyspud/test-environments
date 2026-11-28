#!/usr/bin/env python3
# apply.py <nxnative checkout>: frame generation with Apple's MetalFX frame interpolator (Metal 4), off unless DM_FRAMEGEN=1 in env.txt.
# mfx.patch: dm/gfx/nvn/nvn_mtl.m (the interpolation on the display link, its pixel budget, menu pause) and dm/gfx/msl/fgmv.metal (motion search, HUD kept),
# taken from a public nxnative fork (MIT, Copyright (c) 2026 seedds; see NOTICE) and merged onto upstream; only comments changed. It works on the presented picture
# alone, so it needs nothing from a game's profile. A GPU without the Metal 4 frame interpolator logs that and shows frames as the game draws them.
import os, re, subprocess, sys, tempfile
root = sys.argv[1]; here = os.path.dirname(os.path.abspath(__file__))
src = os.path.join(root, 'dm/gfx/nvn/nvn_mtl.m')
# The patch's once-only red log lines use keys 180-185; upstream adds keys of its own over time, so they are moved just past upstream's highest and its table grown to fit
# (the table's size refuses to compile when a key is past it)
top = max(int(k) for k in re.findall(r'RED_ONCE\((\d+)', open(src).read()))
pt = open(os.path.join(here, 'mfx.patch')).read().split('\n')
pt = [re.sub(r'RED_ONCE\((18[0-9])\b', lambda m: 'RED_ONCE(%d' % (top + 1 + int(m.group(1)) - 180), l) if l.startswith('+') and not l.startswith('+++') else l for l in pt]
tmp = tempfile.NamedTemporaryFile('w', suffix='.patch', delete=False); tmp.write('\n'.join(pt)); tmp.close()
r = subprocess.run(['git', '-C', root, 'apply', '--3way', '--whitespace=nowarn', tmp.name], capture_output=True, text=True)
print((r.stdout + r.stderr).strip()[-400:])
if r.returncode: sys.exit('frame generation patch did not apply to this upstream commit')
s = open(src).read()
n = max(int(k) for k in re.findall(r'RED_ONCE\((\d+)', s)) + 1
s, c = re.subn(r'static int g_red_once\[\d+\];', 'static int g_red_once[%d];' % n, s, count=1)
assert c == 1, 'the RED_ONCE table moved upstream'
# The present's per-ticket tables gain frame generation's own three slots (alloc_i 3-5, present_now): 3 → 6, or slot 3 reads the next table's first entry
for name in ('g_present_alloc4', 'g_present_cb', 'g_present_uv', 'g_present_alloc_fence', 'g_present_alloc_done'):
    s, c = re.subn(r'(static [^;\n(]*\b%s)\[3\];' % name, r'\1[6];', s, count=1)
    assert c == 1, 'the present table %s moved upstream' % name
open(src, 'w').write(s)
assert 'getenv("DM_FRAMEGEN")' in s and '<<<<<<<' not in s and os.path.isfile(os.path.join(root, 'dm/gfx/msl/fgmv.metal')), 'frame generation patch incomplete'
subprocess.run(['git', '-C', root, 'reset', '-q'])   # --3way stages its result; the build reads the working tree either way
print('frame generation added (DM_FRAMEGEN=1 in env.txt turns it on)')
