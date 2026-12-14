#!/usr/bin/env python3
# lod_lite.py <nxnative checkout>: lighter-scene switches for one Switch 2 game build (main 76a489f3...), found by its build hash so no name or ID is written here.
# Run after rscale.py (it extends the frame-step patches rscale.py adds).
#
#   DM_LITE_LOD=<0.25..1>  level-of-detail distance x this factor: objects switch to their low-detail models nearer (1 = the game's own). Default 0.6 in this build.
#                          Five sites in main where the game compares a distance or a screen-error threshold against its LOD switch values; each stub changes only that register
#                          for that compare, so nothing persists in game memory:
#                            inst  +0x2350520  placement instance LOD: s0 = camera-to-instance distance          -> s0 / k   (looks farther: coarser model sooner)
#                            errA  +0x23b7c68  model screen-error LOD: s0 = pixel threshold                      -> s0 / k   (larger threshold: coarser model)
#                            errB  +0x23b80a4  three-level parts variant, same threshold in s0                   -> s0 / k
#                            obj   +0x8f3a20   placed-object update: s11 = squared LOD switch distance           -> s11 * k^2
#                            objb  +0x8f3fa0   batched objects: s0 = squared distance that keeps LOD 0            -> s0 * k^2
#                          Sites and register meanings from the published reverse-engineering notes of Recompia (github.com/Dittobyte/Recompia, GPL-3.0,
#                          its picture-quality notes, for this exact build id); the stubs are our own code. Each stub is placed only when the original instruction
#                          is not PC-relative or a branch and the register it changes is used there or within the next 3 instructions; otherwise a [lite] line says it was left out.
#   DM_CENSUS_SEC=<n>      diagnostic, any game: every n seconds (at least 30) logs the graphics memory census nxnative otherwise only logs under memory pressure
#                          (textures by Metal format, double-held textures, render targets), to see what fills GPU memory.
import glob, os, sys

root = sys.argv[1]
HASH = '76a489f3bd3642fa5e18bd83d32c98ba'
dirs = [os.path.dirname(g) for g in glob.glob(os.path.join(root, 'dm/games/*/game.tsv')) if 'main=' + HASH in open(g).read()]

# ---- loader: DM_LITE_LOD into the state page (+0x808 k, +0x80c k^2) ----
L = os.path.join(root, 'dm/host/loader.c')
s = open(L).read()
a = 'memcpy(dm_fps_state + 0x10, &sc, sizeof sc);'
assert s.count(a) == 1, 'render scale write moved upstream'
s = s.replace(a, a + r'''
    {   // lod_lite.py: level-of-detail distance factor (state +0x808 k, +0x80c k^2; read only by that build's stubs), DM_LITE_LOD, 0.6 unless set
        float k = 0.6f; const char *x = getenv("DM_LITE_LOD");
        if (x) { char *end; float w = strtof(x, &end); if (end != x && !*end && w >= 0.25f && w <= 1.0f) k = w; else LOG("[RED] DM_LITE_LOD=%s: must be 0.25 to 1.0; using 0.6", x); }
        float k2 = k * k; memcpy(dm_fps_state + 0x808, &k, 4); memcpy(dm_fps_state + 0x80c, &k2, 4);
        LOG("DM_LITE_LOD=%.2f: %s", k, k < 1.0f ? "low-detail models nearer (builds with the LOD stubs)" : "the game's own detail distances");
    }''')
open(L, 'w').write(s)
print('lod_lite: DM_LITE_LOD added to the loader')

# ---- graphics: DM_CENSUS_SEC ----
M = os.path.join(root, 'dm/gfx/nvn/nvn_mtl.m')
s = open(M).read()
a = 'void mtl_mem_stat(unsigned long long frame, unsigned long long rss_mb) {\n'
assert s.count(a) == 1 and s.count('void mem_census(const char *why);') == 1 and s.count('static void res_top(') + s.count('void res_top(') >= 1, 'mtl_mem_stat / mem_census moved upstream'
s = s.replace(a, a + r'''    {   // lod_lite.py: DM_CENSUS_SEC=<n> (at least 30): the memory census every n seconds, on a utility queue (it walks the texture tables under their own locks)
        static double every = -1, next_at; static _Atomic int busy;
        if (every < 0) { const char *e = getenv("DM_CENSUS_SEC"); every = e ? atof(e) : 0; if (every > 0 && every < 30) every = 30; if (every > 0) MLOG("[mem] census every %.0f s (DM_CENSUS_SEC)", every); }
        struct timespec ts_; clock_gettime(CLOCK_MONOTONIC, &ts_); double now_ = ts_.tv_sec + ts_.tv_nsec / 1e9;
        if (every > 0 && now_ >= next_at && !atomic_exchange(&busy, 1)) {
            next_at = now_ + every;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ res_top("[mem] periodic"); mem_census("[mem] periodic"); atomic_store(&busy, 0); });
        }
    }
''')
open(M, 'w').write(s)
print('lod_lite: DM_CENSUS_SEC added')

if not dirs:
    print('lod_lite: the profile of this build is not in this checkout; LOD stubs not added'); sys.exit(0)
assert len(dirs) == 1, 'more than one profile with this build'
P = os.path.join(dirs[0], 'patches.py')
t = open(P).read()
line = "FRAME_STEP = {'%s': render_scale}" % HASH
assert t.count(line) == 1, 'run rscale.py first (its FRAME_STEP line is missing)'
t = t.replace(line, r'''
# ---- lod_lite.py: level-of-detail distance stubs (state +0x808 k, +0x80c k^2; 0 = not written: the original instruction alone) ----
_LOD_SITES = [   # (main offset, name, fp register, 'div' = reg / k, 'mul' = reg * k^2)
    (0x2350520, 'inst', 0, 'div'), (0x23b7c68, 'errA', 0, 'div'), (0x23b80a4, 'errB', 0, 'div'),
    (0x8f3a20, 'obj', 11, 'mul'), (0x8f3fa0, 'objb', 0, 'mul'),
]

def _lod(ctx):
    import re, struct, __main__
    from capstone import Cs, CS_ARCH_ARM64, CS_MODE_ARM
    md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
    text = __main__.ORIG_TEXT
    placed = 0
    for S, name, r, op in _LOD_SITES:
        ins = list(md.disasm(bytes(text[S:S + 16]), S))
        if len(ins) < 4:
            print('[lite] LOD %s at %#x left out: not 4 instructions' % (name, S)); continue
        first = ins[0]
        pcrel = first.mnemonic in ('adr', 'adrp', 'b', 'bl', 'br', 'blr', 'ret', 'cbz', 'cbnz', 'tbz', 'tbnz') or first.mnemonic.startswith('b.') \
            or (first.mnemonic.startswith(('ldr', 'prfm')) and '[' not in first.op_str)
        used = any(re.search(r'\bs%d\b' % r, i.op_str) for i in ins)
        # the stub runs before the instruction (as the notes' hooks do): one that writes the register would throw the change away, so it is not this build's site
        clobbers = re.match(r'[sdqv]%d\b' % r, first.op_str) and not first.mnemonic.startswith(('fcmp', 'fccmp', 'st'))
        if pcrel or not used or clobbers:
            why = 'PC-relative' if pcrel else 's%d not used there' % r if not used else 's%d written there' % r
            print('[lite] LOD %s at %#x left out: %s %s (%s)' % (name, S, first.mnemonic, first.op_str, why)); continue
        orig = struct.unpack_from('<I', text, S)[0]
        try: ctx.site(S, struct.pack('<I', orig).hex())
        except AssertionError as e:
            print('[lite] LOD %s at %#x left out: %s' % (name, S, e)); continue
        st = ctx.here()
        ctx.emit(0xa9bd47f0)                                            # stp x16,x17,[sp,#-0x30]!
        ctx.emit(0xad00c7f0)                                            # stp q16,q17,[sp,#0x10]
        ctx.emit(ADRP(16, ctx.here(), ctx.state))                       # adrp x16, state page
        off = 0x808 if op == 'div' else 0x80c
        ctx.emit(0xb9400000 | (off // 4) << 10 | 16 << 5 | 17)          # ldr w17,[x16,#off]
        ctx.emit(0x34000000 | 3 << 5 | 17)                              # cbz w17, keep (+3 instructions)
        ctx.emit(0x1e270230)                                            # fmov s16,w17
        ctx.emit((0x1e201800 if op == 'div' else 0x1e200800) | 16 << 16 | r << 5 | r)   # fdiv / fmul sR, sR, s16
        ctx.emit(0xad40c7f0)                                            # keep: ldp q16,q17,[sp,#0x10]
        ctx.emit(0xa8c347f0)                                            # ldp x16,x17,[sp],#0x30
        ctx.emit(orig)                                                  # the original instruction
        ctx.emit(B(ctx.here(), S + 4))
        ctx.put(S, [B(S, st)], 'lite: LOD %s s%d %s (state +%#x)' % (name, r, '/ k' if op == 'div' else '* k^2', off))
        placed += 1
        print('[lite] LOD %s stub placed at %#x before %s %s' % (name, S, first.mnemonic, first.op_str))
    print('[lite] LOD stubs placed: %d of %d' % (placed, len(_LOD_SITES)))

def _frame(ctx):
    render_scale(ctx); _lod(ctx)

FRAME_STEP = {'@HASH@': _frame}
'''.replace('@HASH@', HASH))
open(P, 'w').write(t)
print('lod_lite: LOD stubs added to the build\'s patches')
