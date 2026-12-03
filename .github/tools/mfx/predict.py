#!/usr/bin/env python3
# Forward prediction for frame generation (DM_FRAMEGEN_PREDICT=1 in env.txt). Applied after apply.py, only when the workflow's
# "predict" input is on. With the switch off at run time the frames are made as before (MetalFX between two presents).
#
# Blending (MetalFX) needs the next present before it can make the frame before it, so each present's own picture is held half a
# present interval (16.7 ms at 30 fps) behind its generated frame. Prediction shows each present on its own tick at once and makes
# the frame after it from that present alone: its pixels moved on by half the motion found between it and the present before
# (fgmv_search / fgmv_pick, the same motion apply.py's patch finds), the still HUD kept from the present. Nothing is held back.
import re, sys

root = sys.argv[1]
src = root + '/dm/gfx/nvn/nvn_mtl.m'
msl = root + '/dm/gfx/msl/fgmv.metal'
s = open(src).read()

def sub1(pat, rep, flags=0):
    global s
    s, n = re.subn(pat, rep, s, count=1, flags=flags)
    assert n == 1, 'anchor not found: ' + pat[:80]

# The switch, before its first use (the display link callback)
sub1(r'(\nstatic int fg_on\(void\); static double fg_fixed\(void\);\n)',
     r'''\1// DM_FRAMEGEN_PREDICT=1: each present shown at once, the frame after it predicted from the present's own motion (fgmv_predict); 0 or unset: MetalFX between two presents
static int fg_predict(void) {
    static int v = -1; if (v >= 0) return v;
    const char *e = getenv("DM_FRAMEGEN_PREDICT"); v = e && atoi(e) > 0;
    if (v) MLOG("frame generation: forward prediction (DM_FRAMEGEN_PREDICT=1): each present shown at once and the frame after it predicted from its own motion; no present held back");
    return v;
}
''')

# The prediction pipeline beside the motion ones
sub1(r'static id<MTLComputePipelineState> g_fgmv_ps\[8\];', 'static id<MTLComputePipelineState> g_fgmv_ps[9];')
sub1(r'enum \{ FGMV_LUMA, FGMV_SEARCH, FGMV_PICK, FGMV_STILL, FGMV_HUD, FGMV_KEEP, FGMV_PSTILL, FGMV_CONF \};',
     'enum { FGMV_LUMA, FGMV_SEARCH, FGMV_PICK, FGMV_STILL, FGMV_HUD, FGMV_KEEP, FGMV_PSTILL, FGMV_CONF, FGMV_PREDICT };')
sub1(r'static const char \*fn\[8\] = \{("fgmv_luma"[^}]*"fgmv_conf")\};', r'static const char *fn[9] = {\1, "fgmv_predict"};')
# the loop right after it
i = s.index('static const char *fn[9]')
j = s.index('for (int i = 0; i < 8; i++) {', i)
assert j - i < 1200, 'pipeline loop moved'
s = s[:j] + 'for (int i = 0; i < 9; i++) {' + s[j + len('for (int i = 0; i < 8; i++) {'):]

# Prediction needs the motion: DM_FRAMEGEN_MV=0 is for the interpolator only
sub1(r'(    if \(e && atoi\(e\) <= 0\) \{ MLOG\("frame generation: no motion given to the interpolator)',
     r'    if (e && atoi(e) <= 0 && fg_predict()) { MLOG("frame generation: DM_FRAMEGEN_MV=0 is for MetalFX; forward prediction finds the motion"); e = NULL; }\n\1')

# fg_keep's last pass: the prediction in place of keeping the HUD over MetalFX's frame
sub1(r'static void fg_keep\(id<MTL4CommandBuffer> cb, int k, int pk, id<MTLTexture> gen\) \{',
     'static void fg_keep(id<MTL4CommandBuffer> cb, int k, int pk, id<MTLTexture> gen, int predict) {')
sub1(r'fgmv_bind\(ce, FGMV_KEEP, col, g_fg_keep, gen, g_fg_pmask\);', 'fgmv_bind(ce, predict ? FGMV_PREDICT : FGMV_KEEP, col, g_fg_keep, gen, g_fg_pmask);')

# fg_encode: no MetalFX with prediction; no prediction without the motion and a writable picture
sub1(r'(\n    \[ce endEncoding\];\n)(    fi\.colorTexture = col; fi\.prevColorTexture = prev; fi\.outputTexture = gen;\n'
     r'(?:    fi\.[^\n]*\n)+?    \[fi encodeToCommandBuffer:cb\];\n)    if \(keep\) fg_keep\(cb, k, pk, gen\);\n',
     lambda m: m.group(1)
     + '    if (fg_predict() && !keep) { static int told; if (!told++) MLOG("[RED] frame generation: forward prediction needs the motion and a picture it can write (format %lu): frames shown as drawn", (unsigned long)col.pixelFormat); g_fg_warm = 0; return; }\n'
     + '    if (!fg_predict()) {\n' + ''.join('    ' + l + '\n' for l in m.group(2).rstrip('\n').split('\n')) + '    }\n'
     + '    if (keep) fg_keep(cb, k, pk, gen, fg_predict());\n')

# The display link: with prediction the present's own picture first, its predicted frame half its interval later (g_fg_owe)
sub1(r'present_now\(gen \? &gt : &it\.t, ', 'present_now(gen && !fg_predict() ? &gt : &it.t, ')
sub1(r'(if \(submitted && gen\) \{ pthread_mutex_lock\(&g_pq_mu\); g_fg_owe = it; )', r'\1if (fg_predict()) g_fg_owe.t = gt; ')

for k in ('fg_predict()', 'FGMV_PREDICT', 'fg_keep(cb, k, pk, gen, fg_predict())', 'gen && !fg_predict() ? &gt : &it.t', 'g_fg_owe.t = gt'):
    assert k in s, k
open(src, 'w').write(s)

m = open(msl).read()
assert 'kernel void fgmv_keep(' in m and 'fgmv_predict' not in m
m += r'''
// Forward prediction (nvn_mtl.m fg_predict, DM_FRAMEGEN_PREDICT=1): the frame half a present interval after the present, from the present alone. The motion v takes a pixel of
// the present to where it was in the previous one (fgmv_pick), so half an interval on it is at p - v/2 and the predicted frame shows at q what the present has at q + v/2
// (the motion read there, smoothed between its 8 px blocks). The HUD and still pixels (keep 1, the three-present still mask) stay as the present has them. Uncovered ground
// and the screen's edges on a turn take the nearest pixel the present has: the one cost of holding nothing back
kernel void fgmv_predict(texture2d<float, access::sample> cur [[texture(0)]], texture2d<half, access::read> keep [[texture(1)]], texture2d<float, access::write> out [[texture(2)]],
                         texture2d<half, access::read> pm [[texture(3)]], texture2d<half, access::sample> mot [[texture(4)]], uint2 g [[thread_position_in_grid]]) {
    if (g.x >= out.get_width() || g.y >= out.get_height()) return;
    half k = keep.read(min(g / 4, uint2(keep.get_width() - 1, keep.get_height() - 1))).r;
    if (k > 0.75h || pm.read(g).r > 0.5h) { out.write(cur.read(g), g); return; }
    constexpr sampler ls(filter::linear, address::clamp_to_edge, coord::normalized);
    float2 size = float2(out.get_width(), out.get_height()), uv = (float2(g) + 0.5f) / size;
    float2 v = float2(mot.sample(ls, uv).xy) * (size / float2(mot.get_width(), mot.get_height()));   // in the picture's pixels
    out.write(cur.sample(ls, uv + 0.5f * v / size), g);
}
'''
open(msl, 'w').write(m)
print('frame generation: forward prediction added (DM_FRAMEGEN_PREDICT=1 in env.txt turns it on)')
