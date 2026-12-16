#!/usr/bin/env python3
# rscale.py <nxnative checkout>: frame-rate and render-scale settings for one Switch 2 game build (main 76a489f3...), found by its build hash so no name or ID is written here.
# Upstream's profile for this build has no frame-rate target and no render-scale stub, so the launcher shows neither. This adds:
#   - present_interval display + fps_target 30: the game advances by the time each frame took (whole 1/60 s ticks), so a 30 fps cap needs no frame step and plays at the
#     right speed (measured in an nxnative fork: a Mac run held 33.33 ms frames, an iPhone played at the right speed). The launcher then offers Frame rate 30 / 60, 30 by default.
#   - render_base / render_cap: the 3D views' base sizes (docked 1920x1080, handheld 1600x900), so the launcher shows the size a render scale gives.
#   - op_mode handheld: starts in handheld mode (fewer pixels, direct touch); the launcher's Console mode still switches.
#   - a render-scale stub at the dynamic-resolution index store (main+0x22cf68): KTGL sizes its 3D views from a ladder of 31 steps of 32x18 (960x540 to 1920x1080); the
#     stub turns the host's scale (state page +0x10, DM_RENDER_SCALE) into a ladder step, never above the game's own. 1.0 = the game's own sizes. The idea and offsets come
#     from an nxnative fork's review of this build (checked there on the Mac); reviewed and written again here. Also lets heat.py's DM_HEAT_SCALE / DM_DYN_SCALE drive it.
import glob, os, sys

root = sys.argv[1]
MAIN = 'main=76a489f3bd3642fa5e18bd83d32c98ba'
dirs = [os.path.dirname(g) for g in glob.glob(os.path.join(root, 'dm/games/*/game.tsv')) if MAIN in open(g).read()]
if not dirs:
    print('rscale: the profile of this build is not in this checkout; nothing changed'); sys.exit(0)
assert len(dirs) == 1, 'more than one profile with this build'
d = dirs[0]
tsv = os.path.join(d, 'game.tsv'); s = open(tsv).read()
keys = {l.split('\t', 1)[0] for l in s.splitlines() if l and not l.startswith('#')}
add = [('present_interval', 'display'), ('fps_target', '30'), ('render_base', '1920x1080 1920x1080'), ('render_cap', '1920x1080 1600x900'), ('op_mode', 'handheld')]
new = [f'{k}\t{v}' for k, v in add if k not in keys]
if new:
    open(tsv, 'a').write('\n# ---- Added by rscale.py (our build) ----\n' + '\n'.join(new) + '\n')
print(f'rscale: profile keys added: {", ".join(k for k, _ in add if k not in keys) or "none (already set)"}')

pp = os.path.join(d, 'patches.py')
if os.path.exists(pp):
    t = open(pp).read()
    assert 'FRAME_STEP' not in t, 'upstream now has its own frame-step patches for this build: check them before adding ours'
else:
    t = '# the rewriter\'s patches of this build (dm/tools/patch_nso.py loads every profile\'s patches.py)\n'
t += r'''
from nso_asm import ADRP, B

_index_store = 0x22cf68   # strb w0,[x19,#0x2a]: the controller stores the ladder index it picked; the views are sized from w0 after it

def render_scale(ctx):
    here, emit = ctx.here, ctx.emit
    ctx.site(_index_store, '60aa0039')
    s = here()
    words = [
        0xa9bd47f0,   # stp x16,x17,[sp,#-0x30]!
        0xad00c7f0,   # stp q16,q17,[sp,#0x10]
        None,         # adrp x16, state page
        0xb9401211,   # ldr w17,[x16,#0x10]     the host scale's bits
        0x34000231,   # cbz w17,keep            unset: the game's own index
        0x52a7f010,   # mov w16,#0x3f800000     1.0
        0x6b10023f,   # cmp w17,w16
        0x540001c2,   # b.hs keep               1.0 or more: the game's own index
        0x1e270230,   # fmov s16,w17
        0x1e302a10,   # fadd s16,s16,s16        2 x scale
        0x1e2e1011,   # fmov s17,#1.0
        0x1e313a10,   # fsub s16,s16,s17        - 1
        0x1e27d011,   # fmov s17,#30.0
        0x1e310a10,   # fmul s16,s16,s17        x 30: 0.5 -> step 0 (960x540), 1.0 -> step 30 (1920x1080)
        0x1e200211,   # fcvtns w17,s16          the nearest step
        0x528003d0,   # mov w16,#30
        0x6b10023f,   # cmp w17,w16
        0x1a903231,   # csel w17,w17,w16,lo     at most 30
        0x6b00023f,   # cmp w17,w0
        0x1a803231,   # csel w17,w17,w0,lo      at most the game's own index: the scale only lowers the size
        0x2a1103e0,   # mov w0,w17
        0xad40c7f0,   # keep: ldp q16,q17,[sp,#0x10]
        0xa8c347f0,   # ldp x16,x17,[sp],#0x30
        0x3900aa60,   # strb w0,[x19,#0x2a]     the original instruction
    ]
    for w in words: emit(ADRP(16, here(), ctx.state) if w is None else w)
    emit(B(here(), _index_store + 4))
    ctx.put(_index_store, [B(_index_store, s)], 'dynamic resolution index: the step of the host render scale below 1.0 (else the game\'s own)')
    ctx.render_scale = 1   # only lowers the game's size: the loader holds DM_RENDER_SCALE to 1.0 at most and the launcher offers the row

FRAME_STEP = {'76a489f3bd3642fa5e18bd83d32c98ba': render_scale}
'''
open(pp, 'w').write(t)
print('rscale: render-scale stub added to the build\'s patches')
