#!/usr/bin/env python3
# tall.py <nxnative checkout>: a taller picture that fills an iPad (or any screen between 1.3:1 and 1.77:1) for one Switch 2 game build (main 76a489f3...), found by its
# build hash so no name or ID is written here. Run after rscale.py, lod_lite.py and fill.py.
# "Anamorphic": the game keeps its 16:9 targets (no extra pixels, no viewport changes); the scene cameras get a frustum of the screen's shape (same horizontal reach,
# more above and below) and the layout camera a canvas of that shape, then the front end stretches the 16:9 picture over the screen. Shapes come out right.
#   Launcher: Fill the screen -> "Full screen (taller view)" = DM_PICTURE_FILL=tall. The front end puts the window's shape in DM_TALL_ASPECT before the host starts
#   (or set DM_TALL_ASPECT=<w/h> yourself); the loader writes it to the state page (+0x810 aspect, +0x814 1920, +0x818 the layout height).
# Three mid hooks (sites from the Recompia project's published notes for this exact build; the code, tall/tall.c, is our own):
#   +0x8cc124   x20 = the camera whose view-projection goes to the render view     tall_cam_submit
#   +0x1f12130  x0  = the camera, the projection builder after its prologue        tall_proj_build
#   +0x1fbab98  x2  = int[2] canvas size of the layout camera                       tall_ui_camera (returns the x2 to use)
# Each stub saves x0-x18, x30, q0-q31 and the flags, calls the C function with the state page, restores everything and runs the original instruction (a b / bl
# there is re-aimed; any other PC-relative instruction leaves the site out, with a [tall] line). tall.c is built with:
#   clang -target aarch64-none-elf -O2 -mcmodel=tiny -ffreestanding -fno-stack-protector -ffixed-x18 -fno-builtin -fno-math-errno -ffunction-sections
#         -fno-asynchronous-unwind-tables -c tall.c && ld.lld -T link.ld tall.o -o tall.elf && llvm-objcopy -O binary tall.elf tall.bin   (PC-relative only, no stack, no x18)
import glob, os, sys

root = sys.argv[1]
HASH = '76a489f3bd3642fa5e18bd83d32c98ba'

# ---- loader: DM_TALL_ASPECT into the state page ----
L = os.path.join(root, 'dm/host/loader.c')
s = open(L).read()
a = 'memcpy(dm_fps_state + 0x10, &sc, sizeof sc);'
assert s.count(a) == 1, 'render scale write moved upstream'
s = s.replace(a, a + r'''
    {   // tall.py: the taller view's shape (state +0x810 float aspect, +0x814 u32 1920, +0x818 u32 layout height; 0 = off), DM_TALL_ASPECT=<w/h> 1.3 to 1.77
        const char *x = getenv("DM_TALL_ASPECT"); float ta = 0; uint32_t tw = 1920, th = 1080;
        if (x && *x && strcmp(x, "0")) { char *end; float w = strtof(x, &end); if (end != x && !*end && w >= 1.3f && w < 1.77f) { ta = w; th = (uint32_t)(1920.0f / w + 0.5f) & ~1u; } else LOG("[RED] DM_TALL_ASPECT=%s: 1.3 to 1.77; keeping 16:9", x); }
        memcpy(dm_fps_state + 0x810, &ta, 4); memcpy(dm_fps_state + 0x814, &tw, 4); memcpy(dm_fps_state + 0x818, &th, 4);
        if (ta > 0) LOG("taller view %.3f: scene and layout cameras of that shape in the 16:9 targets, layout 1920x%u (DM_TALL_ASPECT; builds with the tall stubs)", ta, th);
    }''')
open(L, 'w').write(s)
print('tall: DM_TALL_ASPECT added to the loader')

# ---- front end: DM_PICTURE_FILL=tall (stretched like stretch) and DM_TALL_ASPECT from the window's shape ----
F = os.path.join(root, 'dm/ios/Sources/front_ios.m')
s = open(F).read()
a = '''    return !e ? 0 : !strcmp(e, "zoom") ? 1 : !strcmp(e, "stretch") ? 2 : 0;'''
assert s.count(a) == 1, 'run fill.py first'
s = s.replace(a, '''    return !e ? 0 : !strcmp(e, "zoom") ? 1 : !strcmp(e, "stretch") || !strcmp(e, "tall") ? 2 : 0;   // tall.py: the taller view is drawn 16:9 and stretched''')
a = '''        const char *a = getenv("DM_SCREEN_ASPECT");
        if (a && !strcmp(a, "auto")) {'''
assert s.count(a) == 1, 'picture shape auto block moved upstream'
s = s.replace(a, '''        const char *pf = getenv("DM_PICTURE_FILL");   // tall.py: the taller view takes the window's shape
        if (pf && !strcmp(pf, "tall") && !getenv("DM_TALL_ASPECT")) {
            CGSize sz = self.view.window ? self.view.window.bounds.size : UIScreen.mainScreen.bounds.size; double r = MAX(sz.width, sz.height) / MAX(MIN(sz.width, sz.height), 1);
            char v[16]; if (r >= 1.3 && r < 1.77) snprintf(v, sizeof v, "%.3f", r); else strcpy(v, "0");
            setenv("DM_TALL_ASPECT", v, 1); LOG("front end: taller view: window %.0fx%.0f points (%.3f:1) -> DM_TALL_ASPECT=%s", sz.width, sz.height, r, v);
        }
''' + a)
open(F, 'w').write(s)
T = os.path.join(root, 'dm/games/settings.tsv')
t = open(T).read()
a = '0=Fit (bars),zoom=Zoom to fill (cuts the sides),stretch=Stretch to fill'
assert t.count(a) == 1, 'run fill.py first'
t = t.replace(a, a + ',tall=Full screen (taller view; builds that have it)')
open(T, 'w').write(t)
print('tall: front end and launcher option added')

dirs = [os.path.dirname(g) for g in glob.glob(os.path.join(root, 'dm/games/*/game.tsv')) if 'main=' + HASH in open(g).read()]
if not dirs:
    print('tall: the profile of this build is not in this checkout; stubs not added'); sys.exit(0)
P = os.path.join(dirs[0], 'patches.py')
t = open(P).read()
a = 'def _frame(ctx):\n    render_scale(ctx); _lod(ctx)\n'
assert t.count(a) == 1, 'run lod_lite.py first'
t = t.replace(a, r'''
# ---- tall.py: the taller view's camera stubs (tall/tall.c, state +0x810) ----
_TALL_BLOB = bytes.fromhex(
    '48339352201048bd28f3a7720101271e88eb915248fca7720020211e0101271e04c840fa0014211e44000054c0035fd6281044f91f0100eb00060054'
    '291444f93f0100eba00500542a1844f95f0100eb400500542b1c44f97f0100ebe00400542c2044f99f0100eb800400542d2444f9bf0100eb20040054'
    '2e2844f9df0100ebc00300542f2c44f9ff0100eb60030054a80200b4290100b44a0100b46b0100b48c0100b4ad0100b4ce0100b46f0200b5e8008052'
    '0c000014280080520a000014480080520800001468008052060000148800805204000014a800805202000014c8008052291c48b92a802091407928f8'
    '28050011281c08b903c040bda8f78652c8b0a6726140211e6820201e0201271e214c231e2020221ecd09005402d440bd0501271e4440211e4820201e'
    '844c221e8020251eed0800544318231e48e19a526894a7720501271e28c7915268fcb7726440211e6820201e834c231e6438201e8020251e0501271e'
    '48e19a526894b7726328251e0501271e48e19a526894a7728444251e0401271e48e19a526894b77260d4241e0401271e6444241ead0500542340211e'
    '4820201e10c440bd02e4002f0414502d061c522d288048b9614c211e03c440bd08050011288008b96408041f6608061f0008211e0148542d6108011f'
    '110c562d00d400bd0410051f0518071f06d440bd07e440bd020a111f11e440bd0004121f0140512dc208031f0318532de110011fe314031f0414552d'
    'e000041f121c572d04f440bd220a121f830c061f06f440bd8104101f8000051fc208071f031401bd010401bd002401bd023401bde80300aa20402091'
    'e10308aa4400001448339352201048bd28f3a7720101271e88eb915248fca7720020211e0101271e04c840fa0014211e44000054c0035fd6281044f9'
    '1f0100ebc0020054281444f91f0100eb60020054281844f91f0100eb00020054281c44f91f0100eba0010054282044f91f0100eb40010054282444f9'
    '1f0100ebe0000054282844f91f0100eb80000054282c44f91f0100eb01fdff54288c48b9ea0301aa09050011e80300aa20402091e10308aa498d08b9'
    '1800001448339352201048bd28f3a7720101271e88eb915248fca7720020211e0101271e04c840fa0014211e44000054c0035fd6080040b91f011e71'
    'a1ffff54080440b91fe1107141ffff54288848b92050209108050011288808b9c0035fd6080840f91f0101eb61000054e8031faa23000014080c40f9'
    '1f0101eb61000054280080521e000014081040f91f0101eb610000544800805219000014081440f91f0101eb610000546800805214000014081840f9'
    '1f0101eb61000054880080520f000014081c40f91f0101eb61000054a80080520a000014082040f91f0101eb61000054c800805205000014082440f9'
    '1f0101ebe1030054e8008052295841b989030037224c41bd214841bd49e19a52000040bd6994a7722401271e49e19a524338201e6994b7726020241e'
    '2401271e6444241e0c02005429c7915269fcb7722301271e49e19a526994a7724228231e2301271e4020231ec500005449e19a526994b7722301271e'
    '4020231eec000054c0035fd60908088b2a00261e295140b93f010a6b60ffff54a999995289a9a7722201271e2020221ecdfeff540210211e2020221e'
    '65feff5421c0221e02106c1e6900805203106e1e04106e1e2108621e2288611e2540601e2a0500512b7d0a1b6601621e2b090051290900116a7d0a1b'
    '3f7500714701621e4618661e4718671e2108661ea528611e6308671e8428631e41feff54a118641e220a005c00c0221e0310611e0490621e0590631e'
    '0650641e07d0641e1050651e11d0651e1230661e1370661e14b0661e0808088b2108621e2018601e01106e1e2218601e0020611e40cc601e0204401f'
    '42c0611e4228611e0018621e0204401f42c0611e4228611e0018621e0204401f42c0611e4128611e0018611e0188601e0208611e4318631e2208621e'
    '4418641e2208621e0028631e4518651e2208621e0028641e4618661e2208621e0028651e4718671e2208621e0028661e5018701e2208621e0028671e'
    '5118711e2208621e0028701e5218721e2208621e0028711e5318731e2208621e0028721e2108621e5418741e02f0661e0028731e2118621e0028741e'
    '0028611e0110641e0008611ee101005c2138601e20cc601e0028601e0040621e204801bd010040bd214c01bd097440b9005100bd28050011087400b9'
    'c0035fd600000020c771fc3f182d4454fb21f93f'
)
_TALL_FN = {'cam': 0x0, 'build': 0x260, 'ui': 0x310}
_TALL_SAVE = [0xd10b03ff, 0xa90007e0, 0xa9010fe2, 0xa90217e4, 0xa9031fe6, 0xa90427e8, 0xa9052fea, 0xa90637ec, 0xa9073fee, 0xa90847f0, 0xa9097bf2, 0xd53b4209, 0xf90053e9, 0xad0607e0, 0xad070fe2, 0xad0817e4, 0xad091fe6, 0xad0a27e8, 0xad0b2fea, 0xad0c37ec, 0xad0d3fee, 0xad0e47f0, 0xad0f4ff2, 0xad1057f4, 0xad115ff6, 0xad1267f8, 0xad136ffa, 0xad1477fc, 0xad157ffe]
# sub sp,#0x2c0; x0-x17 pairs at 0..0x88; x18,x30 at 0x90; nzcv at 0xa0; q0-q31 at 0xc0..0x2b0
_TALL_RESTORE = [0xf94053e9, 0xd51b4209, 0xad4607e0, 0xad470fe2, 0xad4817e4, 0xad491fe6, 0xad4a27e8, 0xad4b2fea, 0xad4c37ec, 0xad4d3fee, 0xad4e47f0, 0xad4f4ff2, 0xad5057f4, 0xad515ff6, 0xad5267f8, 0xad536ffa, 0xad5477fc, 0xad557ffe, 0xa94007e0, 0xa9410fe2, 0xa94217e4, 0xa9431fe6, 0xa94427e8, 0xa9452fea, 0xa94637ec, 0xa9473fee, 0xa94847f0, 0xa9497bf2, 0x910b03ff]
_TALL_SITES = [(0x8cc124, 'cam', 20, False), (0x1f12130, 'build', 0, False), (0x1fbab98, 'ui', 2, True)]   # (site, function, register holding its argument, returns the new x2)

def _tall(ctx):
    import struct, __main__
    from capstone import Cs, CS_ARCH_ARM64, CS_MODE_ARM
    from nso_asm import BL
    md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
    text = __main__.ORIG_TEXT
    assert len(_TALL_BLOB) == 1640, 'tall blob'
    plan = []
    for S, fn, r, ret in _TALL_SITES:
        ins = next(md.disasm(bytes(text[S:S + 4]), S), None)
        orig = struct.unpack_from('<I', text, S)[0]
        if ins is None:
            print('[tall] %s at %#x left out: not an instruction' % (fn, S)); return
        relink = None
        if ins.mnemonic in ('b', 'bl'):
            relink = (ins.mnemonic, int(ins.op_str.lstrip('#'), 16))
        elif ins.mnemonic in ('adr', 'adrp', 'br', 'blr', 'ret', 'cbz', 'cbnz', 'tbz', 'tbnz') or ins.mnemonic.startswith('b.')                 or (ins.mnemonic.startswith(('ldr', 'prfm')) and '[' not in ins.op_str):
            print('[tall] %s at %#x left out: %s %s (PC-relative)' % (fn, S, ins.mnemonic, ins.op_str)); return   # all three or none: a half-taller view is worse
        try: ctx.site(S, struct.pack('<I', orig).hex())
        except AssertionError as e:
            print('[tall] %s at %#x left out: %s' % (fn, S, e)); return
        plan.append((S, fn, r, ret, orig, relink, ins))
    blob = ctx.here()                                  # the C functions first, so each stub can call them
    for k in range(0, len(_TALL_BLOB), 4): ctx.emit(struct.unpack_from('<I', _TALL_BLOB, k)[0])
    for S, fn, r, ret, orig, relink, ins in plan:
        st = ctx.here()
        for w in _TALL_SAVE: ctx.emit(w)
        ctx.emit(0xaa0003e0 | r << 16)                 # mov x0, xR (the argument)
        ctx.emit(ADRP(1, ctx.here(), ctx.state))       # adrp x1, state page
        ctx.emit(BL(ctx.here(), blob + _TALL_FN[fn]))  # bl the function
        if ret: ctx.emit(0xf9000be0)                   # str x0, [sp, #0x10]: the saved x2 takes the returned one
        for w in _TALL_RESTORE: ctx.emit(w)
        if relink: ctx.emit((BL if relink[0] == 'bl' else B)(ctx.here(), relink[1]))
        else: ctx.emit(orig)                           # the original instruction
        ctx.emit(B(ctx.here(), S + 4))
        ctx.put(S, [B(S, st)], 'tall: %s hook before %s %s (tall.c, state +0x810)' % (fn, ins.mnemonic, ins.op_str))
        print('[tall] %s stub placed at %#x before %s %s' % (fn, S, ins.mnemonic, ins.op_str))
    print('[tall] taller view stubs placed: %d of 3' % len(plan))

def _frame(ctx):
    render_scale(ctx); _lod(ctx); _tall(ctx)
''')
open(P, 'w').write(t)
print('tall: taller view stubs added to the build\'s patches')
