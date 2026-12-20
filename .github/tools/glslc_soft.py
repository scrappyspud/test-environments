#!/usr/bin/env python3
"""Best-effort run-time shader capture (any game; on only when the workflow sets DM_GLSLC_SOFT=1).

A game whose main holds GLSL sources and imports glslcCompile gets a GLSLC capture boot in the Mac host before
the shader split. On the GitHub macOS runner some of these games submit no shader inside the capture window
(headless, paravirtual GPU), so the packer stops with "captured only 0 run-time shaders" although its offline
split (shaders compiled into main and the RomFS) may already cover the game. With DM_GLSLC_SOFT=1 that failure
is logged and the build goes on from the offline split; a shader the game later compiles that the split lacks
shows in the play log as "[RED] shader ... is not in the shader map" and that draw is skipped.
Usage: glslc_soft.py <nxnative checkout>"""
import sys
from pathlib import Path

p = Path(sys.argv[1]) / 'scripts/build_ipa_from_nsp.py'
s = p.read_text()
old = "    observed_glslc = capture_glslc(repo, {v: dirs[v] for v in sv}, pkg_ver, patched, work, env, logs, g) if glslc else None\n"
assert s.count(old) == 1, 'capture_glslc call moved upstream'
new = ("    try:\n"
       "        observed_glslc = capture_glslc(repo, {v: dirs[v] for v in sv}, pkg_ver, patched, work, env, logs, g) if glslc else None\n"
       "    except BuildError as e:\n"
       "        if os.environ.get('DM_GLSLC_SOFT') != '1': raise\n"
       "        say(f'[RED] run-time shader capture failed ({e}); DM_GLSLC_SOFT=1: going on with the offline shader split only')\n"
       "        observed_glslc = None\n")
s = s.replace(old, new)
p.write_text(s)
print('GLSLC capture: best-effort when DM_GLSLC_SOFT=1')
