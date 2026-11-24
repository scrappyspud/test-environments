#!/usr/bin/env python3
# apply.py <nxnative checkout>: frame generation with Apple's MetalFX frame interpolator (Metal 4), off unless DM_FRAMEGEN=1 in env.txt.
# mfx.patch: dm/gfx/nvn/nvn_mtl.m (the interpolation on the display link, its pixel budget, menu pause) and dm/gfx/msl/fgmv.metal (motion search, HUD kept),
# taken from a public nxnative fork (MIT, Copyright (c) 2026 seedds; see NOTICE) and merged onto upstream; only comments changed. It works on the presented picture
# alone, so it needs nothing from a game's profile. A GPU without the Metal 4 frame interpolator logs that and shows frames as the game draws them.
import os, subprocess, sys
root = sys.argv[1]; here = os.path.dirname(os.path.abspath(__file__))
r = subprocess.run(['git', '-C', root, 'apply', '--3way', '--whitespace=nowarn', os.path.join(here, 'mfx.patch')], capture_output=True, text=True)
print((r.stdout + r.stderr).strip()[-400:])
if r.returncode: sys.exit('frame generation patch did not apply to this upstream commit')
s = open(os.path.join(root, 'dm/gfx/nvn/nvn_mtl.m')).read()
assert 'getenv("DM_FRAMEGEN")' in s and '<<<<<<<' not in s and os.path.isfile(os.path.join(root, 'dm/gfx/msl/fgmv.metal')), 'frame generation patch incomplete'
subprocess.run(['git', '-C', root, 'reset', '-q'])   # --3way stages its result; the build reads the working tree either way
print('frame generation added (DM_FRAMEGEN=1 in env.txt turns it on)')
