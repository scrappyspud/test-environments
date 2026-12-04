#!/usr/bin/env python3
# Forward prediction for frame generation, and the frame generation switches in the in-game menu. Applied after apply.py, only when the workflow's
# fg input is metalfx-predict. Needs DM_FRAMEGEN=1 in env.txt, as MetalFX's frame generation does.
#
# Blending (MetalFX) needs the next present before it can make the frame before it, so each present's own picture is held half a present interval
# (16.7 ms at 30 fps) behind its generated frame. Prediction shows each present on its own tick at once and makes the frame after it from that
# present alone: its pixels moved on by half the motion found between it and the present before (fgmv_search / fgmv_pick, the motion apply.py's
# patch finds), the still HUD kept from the present. Nothing is held back.
#
# The first prediction build (fgmv_predict moving every pixel by its own 1/8 pixel's vector) shimmered like heat haze: every other frame a guess and
# the next present snapping back, so the search's noise (grass, water, flat ground: vectors of a pixel or two that are not motion) wobbled at 30 Hz.
# Now, with DM_FRAMEGEN_PREDICT_SAFE (on by default): a vector unlike its 3x3 neighbours takes their median; where the neighbours disagree (an edge,
# what a model uncovers) or fgmv_conf does not trust the motion, the present's own pixels stay; motion under 1.5 px a frame is held still (fading in
# to 3 px). DM_FRAMEGEN_PREDICT_STRENGTH scales the step (0.25-1).
#
# Live (the in-game menu; front_ios.m dm_setting_live -> dm_fg_live): DM_FG_MODE off / metalfx / predict, DM_FRAMEGEN_MV (MetalFX given our motion),
# DM_FRAMEGEN_PREDICT_STRENGTH, DM_FRAMEGEN_PREDICT_SAFE. The rows are in settings.tsv's Performance section; a value env.txt sets is shown, not changed.
import re, sys

root = sys.argv[1]
src = root + '/dm/gfx/nvn/nvn_mtl.m'
msl = root + '/dm/gfx/msl/fgmv.metal'
ios = root + '/dm/ios/Sources/front_ios.m'
tsv = root + '/dm/games/settings.tsv'
s = open(src).read()

def sub1(pat, rep, flags=0):
    global s
    s, n = re.subn(pat, rep, s, count=1, flags=flags)
    assert n == 1, 'anchor not found: ' + pat[:80]

# The switches, before their first use (the display link callback)
sub1(r'(\nstatic int fg_on\(void\); static double fg_fixed\(void\);\n)',
     r'''\1// Frame generation's live switches (fg_mode: 0 off, 1 MetalFX between two presents, 2 forward prediction; g_fgx_mv: MetalFX given our motion;
// g_fgx_str, g_fgx_safe: fgmv_predict's function constants, its pipeline remade when they change). From the environment at start, then the in-game menu (dm_fg_live)
static _Atomic int g_fgx_mode = -1, g_fgx_mv = 1, g_fgx_safe = 1, g_fgx_dirty = 1, g_fgx_reset = 0; static _Atomic float g_fgx_str = 1.0f, g_fgx_mfx = 1.0f;
static const char *const g_fgx_hold_name[3] = {"off", "light", "strong"};
static int fgx_hold_of(const char *v) { int h = v ? atoi(v) : 1; return h < 0 ? 0 : h > 2 ? 2 : h; }
static int fgx_mode_of(const char *v) {
    if (!v) return -1;
    return !strcmp(v, "off") || !strcmp(v, "0") ? 0 : !strcmp(v, "metalfx") || !strcmp(v, "1") ? 1 : !strcmp(v, "predict") || !strcmp(v, "2") ? 2 : -1;
}
static void fgx_init(void) {
    static _Atomic int done; if (atomic_exchange(&done, 1)) return;
    const char *e = getenv("DM_FG_MODE"); int m = fgx_mode_of(e);
    if (m < 0) { const char *p = getenv("DM_FRAMEGEN_PREDICT"); m = p && atoi(p) > 0 ? 2 : 1; }
    atomic_store(&g_fgx_mode, m);
    e = getenv("DM_FRAMEGEN_MV"); atomic_store(&g_fgx_mv, e ? atoi(e) > 0 : 1);
    e = getenv("DM_FRAMEGEN_PREDICT_STRENGTH"); float st = e ? (float)atof(e) : 1.0f; if (!(st >= 0.0f && st <= 1.5f)) st = 1.0f; atomic_store(&g_fgx_str, st);
    e = getenv("DM_FRAMEGEN_PREDICT_SAFE"); atomic_store(&g_fgx_safe, fgx_hold_of(e));
    e = getenv("DM_FG_MFX_SCALE"); float mf = e ? (float)atof(e) : 1.0f; if (!(mf >= 0.5f && mf <= 1.0f)) mf = 1.0f; atomic_store(&g_fgx_mfx, mf);
    MLOG("frame generation mode: %s; MetalFX given our motion %s; MetalFX at %.2f of the size; prediction strength %.2f, hold %s (DM_FG_MODE and the rest switch in the in-game menu)",
         m == 0 ? "off" : m == 2 ? "forward prediction, no present held back" : "MetalFX between two presents", atomic_load(&g_fgx_mv) ? "on" : "off", mf, st, g_fgx_hold_name[atomic_load(&g_fgx_safe)]);
}
static int fg_mode(void) { fgx_init(); return atomic_load(&g_fgx_mode); }
static int fg_predict(void) { return fg_mode() == 2; }
''')

# The prediction pipeline beside the motion ones, made with its two constants (remade by fg_keep after a change)
sub1(r'static id<MTLComputePipelineState> g_fgmv_ps\[8\];',
     r'''static id<MTLComputePipelineState> g_fgmv_ps[9]; static id<MTLLibrary> g_fgmv_lib;
static id<MTLFunction> fgx_predict_fn(id<MTLLibrary> lib, NSError **err) {
    MTLFunctionConstantValues *pc = [MTLFunctionConstantValues new];
    float st = atomic_load(&g_fgx_str); int sf = atomic_load(&g_fgx_safe);
    [pc setConstantValue:&st type:MTLDataTypeFloat atIndex:1]; [pc setConstantValue:&sf type:MTLDataTypeInt atIndex:2];
    return [lib newFunctionWithName:@"fgmv_predict" constantValues:pc error:err];
}''')
sub1(r'enum \{ FGMV_LUMA, FGMV_SEARCH, FGMV_PICK, FGMV_STILL, FGMV_HUD, FGMV_KEEP, FGMV_PSTILL, FGMV_CONF \};',
     'enum { FGMV_LUMA, FGMV_SEARCH, FGMV_PICK, FGMV_STILL, FGMV_HUD, FGMV_KEEP, FGMV_PSTILL, FGMV_CONF, FGMV_PREDICT };')
sub1(r'static const char \*fn\[8\] = \{("fgmv_luma"[^}]*"fgmv_conf")\};', r'static const char *fn[9] = {\1, "fgmv_predict"};')
i = s.index('static const char *fn[9]')
j = s.index('for (int i = 0; i < 8; i++) {', i)
assert j - i < 1200, 'pipeline loop moved'
s = s[:j] + 'for (int i = 0; i < 9; i++) {' + s[j + len('for (int i = 0; i < 8; i++) {'):]
sub1(r'(id<MTLFunction> f = !lib \? nil : i == FGMV_HUD \? \[lib newFunctionWithName:@\(fn\[i\]\) constantValues:cv error:&err\] : )\[lib newFunctionWithName:@\(fn\[i\]\)\];',
     r'\1i == FGMV_PREDICT ? fgx_predict_fn(lib, &err) : [lib newFunctionWithName:@(fn[i])];')
sub1(r'(NSError \*err = nil; id<MTLLibrary> lib = host_lib\("fgmv", &err\);)', r'\1 g_fgmv_lib = lib; atomic_store(&g_fgx_dirty, 0);')
sub1(r'ad\.maxTextureBindCount = 5;   // fgmv_keep reads the motion at 4', 'ad.maxTextureBindCount = 6;   // fgmv_keep reads the motion at 4, fgmv_predict the trust at 5')

# The motion is always found (prediction and the menu need it); DM_FRAMEGEN_MV=0 / the menu only keep it from MetalFX (fg_encode)
sub1(r'(    if \(e && atoi\(e\) <= 0\) \{ MLOG\("frame generation: no motion given to the interpolator)',
     r'    if (e && atoi(e) <= 0) { MLOG("frame generation: DM_FRAMEGEN_MV=0: MetalFX finds its own motion; ours is still found, for prediction and the in-game menu"); e = NULL; }\n\1')

# fg_keep: the prediction (remade after a change of its constants) in place of keeping the HUD over MetalFX's frame
sub1(r'static void fg_keep\(id<MTL4CommandBuffer> cb, int k, int pk, id<MTLTexture> gen\) \{\n',
     r'''static void fg_keep(id<MTL4CommandBuffer> cb, int k, int pk, id<MTLTexture> gen, int predict) {
    if (predict && atomic_exchange(&g_fgx_dirty, 0) && g_fgmv_lib) {   // the old pipeline kept: a command buffer still on the GPU may use it
        static NSMutableArray *old; if (!old) old = [NSMutableArray new];
        NSError *err = nil; id<MTLFunction> f = fgx_predict_fn(g_fgmv_lib, &err);
        id<MTLComputePipelineState> ps = f ? [g_dev newComputePipelineStateWithFunction:f error:&err] : nil;
        if (ps) { if (g_fgmv_ps[FGMV_PREDICT]) [old addObject:g_fgmv_ps[FGMV_PREDICT]]; g_fgmv_ps[FGMV_PREDICT] = ps; MLOG("frame generation: prediction strength %.2f, hold %s", atomic_load(&g_fgx_str), g_fgx_hold_name[atomic_load(&g_fgx_safe)]); }
        else MLOG("[RED] frame generation: the prediction could not be remade (%s): the last one stays", err.description.UTF8String);
    }
''')
sub1(r'fgmv_bind\(ce, FGMV_KEEP, col, g_fg_keep, gen, g_fg_pmask\); \[g_fgmv_args setTexture:g_fg_motion\.gpuResourceID atIndex:4\];',
     'fgmv_bind(ce, predict ? FGMV_PREDICT : FGMV_KEEP, col, g_fg_keep, gen, g_fg_pmask); [g_fgmv_args setTexture:g_fg_motion.gpuResourceID atIndex:4]; '
     'if (predict) [g_fgmv_args setTexture:g_fg_conf.gpuResourceID atIndex:5];')

# MetalFX at a smaller size (DM_FG_MFX_SCALE, the menu's MetalFX size): the present keeps its full-size copy (real frames stay sharp); frame generation works on a smaller copy
# of it (sm, by fg_scale) and its frame (gsm) is brought back to full size into gen (fg_scale again: the present shows gen as before, no second MetalFX upscaler size).
# Not with the picture already copied at its shown size (scaled) or with our motion: MetalFX finds its own there
sub1(r'static struct \{ id<MTLTexture> tex, old, gen, gen_old, lum, lum_old; uint64_t serial, gen_serial, seq; int gen_ok; ',
     'static struct { id<MTLTexture> tex, old, gen, gen_old, lum, lum_old, sm, sm_old, gsm, gsm_old; uint64_t serial, gen_serial, seq; int gen_ok, small; ')
sub1(r'static id<MTLBuffer> g_fg_uv\[SNAP_MAX\];', 'static id<MTLBuffer> g_fg_uv[2 * SNAP_MAX];   // a slot\'s second (k + SNAP_MAX): bringing a smaller MetalFX frame back to full size')
sub1(r'(    if \(g_snap\[k\]\.lum_old\) \{ \[g_snap_res removeAllocation:g_snap\[k\]\.lum_old\]; \[g_snap_res commit\]; g_snap\[k\]\.lum_old = nil; \}\n)',
     r'\1    if (g_snap[k].sm_old) { [g_snap_res removeAllocation:g_snap[k].sm_old]; [g_snap_res commit]; g_snap[k].sm_old = nil; }\n'
     r'    if (g_snap[k].gsm_old) { [g_snap_res removeAllocation:g_snap[k].gsm_old]; [g_snap_res commit]; g_snap[k].gsm_old = nil; }\n')
sub1(r'(\n    if \(fg_on\(\)\) \{   // the frame between the previous present and this one \(frame generation\))',
     r"""
    g_snap[k].small = 0;
    if (fg_on() && fg_mode() == 1 && !scaled && !atomic_load(&g_fgx_mv)) {   // MetalFX at a smaller size: a smaller copy of the present's for it alone
        float f = atomic_load(&g_fgx_mfx);
        NSUInteger sw = (NSUInteger)lround(dst.width * f), sh = (NSUInteger)lround(dst.height * f);
        if (f < 0.99f && sw >= 64 && sh >= 64) {
            id<MTLTexture> sm = g_snap[k].sm;
            if (!sm || sm.width != sw || sm.height != sh || sm.pixelFormat != dst.pixelFormat) {
                MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:dst.pixelFormat width:sw height:sh mipmapped:NO];
                d.storageMode = MTLStorageModePrivate; d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
                g_snap[k].sm_old = sm; sm = [g_dev newTextureWithDescriptor:d];
                if (sm) { [g_snap_res addAllocation:sm]; [g_snap_res commit]; }
                g_snap[k].sm = sm;
                MLOG("frame generation: MetalFX at %.2f of the size, %lux%lu (the present keeps %lux%lu)", f, (unsigned long)sw, (unsigned long)sh, (unsigned long)dst.width, (unsigned long)dst.height);
            }
            NSUInteger r[4] = {0, 0, dst.width, dst.height};
            g_snap[k].small = sm && fg_scale(cb, k, dst, sm, r);
        }
    }\1""")
sub1(r'(    id<MTLTexture> col = g_snap\[k\]\.tex, prev = pk >= 0 \? g_snap\[pk\]\.tex : nil;\n)    id<MTL4FXFrameInterpolator> fi = fg_for\(col\);\n',
     r"""\1    int small = !fg_predict() && pk >= 0 && g_snap[k].small && g_snap[pk].small && g_snap[k].sm.width == g_snap[pk].sm.width && g_snap[k].sm.height == g_snap[pk].sm.height;
    id<MTLTexture> fcol = small ? g_snap[k].sm : col, fprev = small ? g_snap[pk].sm : prev;
    id<MTL4FXFrameInterpolator> fi = fg_for(fcol);
""")
sub1(r'(d\.usage = fi\.outputTextureUsage \| MTLTextureUsageShaderRead )(\| \(fg_mv_on\(\) && fg_keep_fmt\(col\.pixelFormat\))', r'\1| MTLTextureUsageRenderTarget \2')
sub1(r'(        serial_put\(g_snap\[k\]\.gen_serial, gen\); g_snap\[k\]\.gen = gen;\n    \}\n)',
     r"""\1    id<MTLTexture> gsm = g_snap[k].gsm;
    if (small && (!gsm || gsm.width != fcol.width || gsm.height != fcol.height || gsm.pixelFormat != fcol.pixelFormat)) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fcol.pixelFormat width:fcol.width height:fcol.height mipmapped:NO];
        d.storageMode = MTLStorageModePrivate; d.usage = fi.outputTextureUsage | MTLTextureUsageShaderRead;
        g_snap[k].gsm_old = gsm; gsm = [g_dev newTextureWithDescriptor:d];
        if (!gsm) { small = 0; fcol = col; fprev = prev; fi = fg_for(col); if (!fi) return; }
        else { [g_snap_res addAllocation:gsm]; [g_snap_res commit]; }
        g_snap[k].gsm = gsm;
    }
""")
sub1(r'    fi\.colorTexture = col; fi\.prevColorTexture = prev; fi\.outputTexture = gen;\n', '    fi.colorTexture = fcol; fi.prevColorTexture = fprev; fi.outputTexture = small ? gsm : gen;\n')
sub1(r'(    \[fi encodeToCommandBuffer:cb\];\n)', r'\1    if (small) { NSUInteger r[4] = {0, 0, gsm.width, gsm.height}; if (!fg_scale(cb, k + SNAP_MAX, gsm, gen, r)) { g_fg_warm = 0; return; } }\n')

# fg_encode: a menu change starts the history again (and clears the motion MetalFX may no longer be given); off makes nothing; MetalFX takes our motion only when asked
sub1(r'(static void fg_encode\(id<MTL4CommandBuffer> cb, int k, int pk, double period\) \{\n    g_snap\[k\]\.gen_ok = 0;\n)',
     r'\1    if (atomic_exchange(&g_fgx_reset, 0)) { g_fg_warm = 0; g_fg_clear = 1; }\n    if (fg_mode() == 0) { g_fg_warm = 0; return; }\n')
sub1(r'(    int mv = fg_mv_on\(\) && g_fg_tiles && g_snap\[k\]\.lum && g_snap\[pk\]\.lum && g_snap\[k\]\.lum\.width == g_snap\[pk\]\.lum\.width && g_snap\[k\]\.lum\.height == g_snap\[pk\]\.lum\.height);',
     r'\1 && !small && (fg_predict() || atomic_load(&g_fgx_mv));')
sub1(r'(\n    \[ce endEncoding\];\n)(    fi\.colorTexture = fcol; fi\.prevColorTexture = fprev; fi\.outputTexture = small \? gsm : gen;\n'
     r'(?:    fi\.[^\n]*\n)+?    \[fi encodeToCommandBuffer:cb\];\n    if \(small\)[^\n]*\n)    if \(keep\) fg_keep\(cb, k, pk, gen\);\n',
     lambda m: m.group(1)
     + '    if (fg_predict() && !keep) { static int told; if (!told++) MLOG("[RED] frame generation: forward prediction needs the motion and a picture it can write (format %lu): frames shown as drawn", (unsigned long)col.pixelFormat); g_fg_warm = 0; return; }\n'
     + '    if (!fg_predict()) {\n' + ''.join('    ' + l + '\n' for l in m.group(2).rstrip('\n').split('\n')) + '    }\n'
     + '    if (keep) fg_keep(cb, k, pk, gen, fg_predict());\n')

# The in-game menu's entry (front_ios.m dm_setting_live): whether the running game takes env at once; with a value, applies it
sub1(r'(\nstatic void snap_commit_wait\(uint64_t v\) \{ if \(v\) rec_note_wait\(&g_snap_cmt, v\); \}\n)',
     r'''
int dm_fg_live(const char *env, const char *value);
int dm_fg_live(const char *env, const char *value) {
    if (!env || !fg_on()) return 0;
    int k = !strcmp(env, "DM_FG_MODE") ? 0 : !strcmp(env, "DM_FRAMEGEN_MV") ? 1 : !strcmp(env, "DM_FRAMEGEN_PREDICT_STRENGTH") ? 2 : !strcmp(env, "DM_FRAMEGEN_PREDICT_SAFE") ? 3 : !strcmp(env, "DM_FG_MFX_SCALE") ? 4 : -1;
    if (k < 0) return 0;
    if (!value) return 1;
    fgx_init();
    if (k == 0) { int m = fgx_mode_of(value); if (m < 0) return 1; atomic_store(&g_fgx_mode, m); }
    if (k == 1) atomic_store(&g_fgx_mv, atoi(value) > 0);
    if (k == 2) { float st = (float)atof(value); if (st >= 0.0f && st <= 1.5f) atomic_store(&g_fgx_str, st); atomic_store(&g_fgx_dirty, 1); }
    if (k == 3) { atomic_store(&g_fgx_safe, fgx_hold_of(value)); atomic_store(&g_fgx_dirty, 1); }
    if (k == 4) { float f = (float)atof(value); if (f >= 0.5f && f <= 1.0f) atomic_store(&g_fgx_mfx, f); }
    atomic_store(&g_fgx_reset, 1);
    MLOG("frame generation: %s=%s (in-game menu)", env, value);
    return 1;
}\1''')

# The display link: with prediction the present's own picture first, its predicted frame half its interval later (g_fg_owe)
sub1(r'present_now\(gen \? &gt : &it\.t, ', 'present_now(gen && !fg_predict() ? &gt : &it.t, ')
sub1(r'(if \(submitted && gen\) \{ pthread_mutex_lock\(&g_pq_mu\); g_fg_owe = it; )', r'\1if (fg_predict()) g_fg_owe.t = gt; ')

for k in ('g_snap[k].small = sm && fg_scale', 'fg_scale(cb, k + SNAP_MAX, gsm, gen, r)', 'int dm_fg_live(', 'FGMV_PREDICT ? fgx_predict_fn', 'fg_keep(cb, k, pk, gen, fg_predict())', 'gen && !fg_predict() ? &gt : &it.t', 'g_fg_owe.t = gt', 'atIndex:5]'):
    assert k in s, k
open(src, 'w').write(s)

m = open(msl).read()
assert 'kernel void fgmv_keep(' in m and 'fgmv_predict' not in m and '#define FGMV_BAD' in m
m += r'''
// Forward prediction (nvn_mtl.m fg_predict): the frame half a present interval after the present, from the present alone. The motion v takes a pixel of the present to where it
// was in the previous one (fgmv_pick), so half an interval on it is at p - v/2 and the predicted frame shows at q what the present has at q + v/2. The HUD and still pixels (keep 1,
// the three-present still mask) stay as the present has them. FGMV_PSAFE (DM_FRAMEGEN_PREDICT_SAFE, on): a vector unlike its 3x3 neighbours takes their median; neighbours that
// disagree (an edge, what a model uncovers) or motion fgmv_conf does not trust leave the present's pixels; under 1.5 px a frame (the search's noise on grass, water, flat ground,
// the heat-haze shimmer of the first build) stays still, fading in to 3 px. FGMV_PSTR (DM_FRAMEGEN_PREDICT_STRENGTH) scales the step
constant float FGMV_PSTR [[function_constant(1)]];
constant int FGMV_PSAFE [[function_constant(2)]];   // 0 off, 1 light, 2 strong
static float fgmv_med9(thread float *a) {
    for (int i = 0; i < 5; i++) { int m = i; for (int j = i + 1; j < 9; j++) if (a[j] < a[m]) m = j; float t = a[i]; a[i] = a[m]; a[m] = t; }
    return a[4];
}
kernel void fgmv_predict(texture2d<float, access::sample> cur [[texture(0)]], texture2d<half, access::read> keep [[texture(1)]], texture2d<float, access::write> out [[texture(2)]],
                         texture2d<half, access::read> pm [[texture(3)]], texture2d<half, access::sample> mot [[texture(4)]], texture2d<half, access::read> conf [[texture(5)]],
                         uint2 g [[thread_position_in_grid]]) {
    if (g.x >= out.get_width() || g.y >= out.get_height()) return;
    half k = keep.read(min(g / 4, uint2(keep.get_width() - 1, keep.get_height() - 1))).r;
    if (k > 0.75h || pm.read(g).r > 0.5h) { out.write(cur.read(g), g); return; }
    constexpr sampler ls(filter::linear, address::clamp_to_edge, coord::normalized);
    float2 size = float2(out.get_width(), out.get_height()), uv = (float2(g) + 0.5f) / size;
    float2 msz = float2(mot.get_width(), mot.get_height()), sc = size / msz;   // the motion is in its own (1/8 size) pixels
    float2 v = float2(mot.sample(ls, uv).xy);
    float hold = 1.0f;
    if (FGMV_PSAFE > 0) {
        int2 cm = int2(msz) - 1, c = clamp(int2((float2(g) + 0.5f) / sc), int2(0), cm);
        float xs[9], ys[9]; float2 n[9]; int i = 0;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++, i++) { n[i] = float2(mot.read(uint2(clamp(c + int2(x, y), int2(0), cm))).xy); xs[i] = n[i].x; ys[i] = n[i].y; }
        float2 med = float2(fgmv_med9(xs), fgmv_med9(ys));
        float tol = 1.0f + length(med) / 3.0f, dev = 0.0f;
        for (int j = 0; j < 9; j++) dev += length(n[j] - med);
        dev /= 9.0f;
        if (length(v - med) > tol) v = med;
        float inc = dev / tol;   // 0: the neighbours agree; 1 and more: they disagree
        hold = 1.0f - smoothstep(0.5f, 1.5f, inc);
        if (c.x < int(conf.get_width()) && c.y < int(conf.get_height()) && float(conf.read(uint2(c)).r) > FGMV_BAD) hold = 0.0f;
        float dz = smoothstep(1.5f, 3.0f, length(v * sc));
        hold *= FGMV_PSAFE >= 2 ? dz : mix(1.0f, dz, smoothstep(0.15f, 0.5f, inc));   // light: small motion its neighbours share (a slow pan) moves; noise stays still
    }
    float2 vp = v * sc * (FGMV_PSTR * hold);   // in the picture's pixels
    out.write(cur.sample(ls, uv + 0.5f * vp / size), g);
}
'''
open(msl, 'w').write(m)

f = open(ios).read()
a = '    if (!strcmp(env, "DM_RUMBLE")) {'
assert f.count(a) == 1 and 'dm_fg_live' not in f
i = f.index('\n', f.index(a)) + 1
f = f[:i] + '    { extern int dm_fg_live(const char *env, const char *value); if (dm_fg_live(env, value)) return true; }   // frame generation (nvn_mtl.m)\n' + f[i:]
open(ios, 'w').write(f)

t = open(tsv).read()
assert 'DM_FG_MODE' not in t
t = t.rstrip('\n') + '\n' + '\n'.join([
    'DM_FG_MODE\tchoice\toff=Off,metalfx=MetalFX blend,predict=Prediction\tmetalfx\talways\tPerformance\tFrame generation\tNeeds DM_FRAMEGEN=1 in env.txt. Blend: cleanest picture, about 17 ms more input lag. Prediction: no added lag, cooler, rougher on fast turns.',
    'DM_FRAMEGEN_MV\ttoggle\t-\t0\talways\tPerformance\tBlend with our motion\tOff: MetalFX finds the motion itself.\tneeds=DM_FG_MODE=metalfx',
    'DM_FRAMEGEN_PREDICT_STRENGTH\tchoice\t0.25=25%,0.5=50%,0.75=75%,1=100%\t0.75\talways\tPerformance\tPrediction strength\tLower: less shimmer, a little less smooth.\tneeds=DM_FG_MODE=predict',
    'DM_FRAMEGEN_PREDICT_SAFE\tchoice\t0=Off,1=Light,2=Strong\t1\talways\tPerformance\tHold unsure motion\tLight: holds noise and edges, slow pans stay smooth. Strong: holds all small motion, least shimmer.\tneeds=DM_FG_MODE=predict',
    'DM_FG_MFX_SCALE\tchoice\t1=Full,0.75=75%,0.6=60%\t0.75\talways\tPerformance\tMetalFX size\tThe made-up frames only: real frames stay full size. Smaller is cooler. Not with Blend with our motion.\tneeds=DM_FG_MODE=metalfx',
]) + '\n'
open(tsv, 'w').write(t)
print('frame generation: forward prediction and the in-game menu switches added (DM_FRAMEGEN=1 in env.txt; mode, motion, strength and hold in the menu)')
