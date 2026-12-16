#!/usr/bin/env python3
# view_shape.py <nxnative checkout>: the screen's own shape for the one profile whose render size stub scales a single 1280x720 constant set after nn::vi::CreateLayer
# (found by that stub's code, so no name or ID is written here). The game sizes its swapchain, every screen-sized target and its HUD layout from that constant, so the
# stub can hand it a size of another shape: width 1280 x render scale as before, height = width / the screen's shape. Run after fill.py (and after tall.py, if that ran).
#   Launcher: Fill the screen -> "Full screen (game's own view)" = DM_PICTURE_FILL=tall. The front end puts the window's shape in DM_TALL_ASPECT before the host starts
#   (or set DM_TALL_ASPECT=<w/h> yourself in env.txt, 1.3 to 1.77: 1.6 = 16:10); the loader writes it to the state page (+0x810, float). 0 / unset = the game's 16:9.
#   The present then reports the taller picture and upstream's front end lays the view out in that shape, so Fit fills the screen with no bars and no stretching.
# Untested on the game until played: if its camera or HUD assume 16:9, the picture may stretch or the HUD sit off; Fill the screen -> Fit (bars) puts it back.
import glob, os, re, sys

root = sys.argv[1]

# ---- the stub: height from the shape when one is written ----
cands = [p for p in glob.glob(os.path.join(root, 'dm/games/*/patches.py'))
         if 'def render_size(ctx)' in (t := open(p).read()) and '_ZN2nn2vi11CreateLayerEPPNS0_5LayerEPNS0_7DisplayE' in t and '0x52801690,   # mov w16,#180' in t]
assert len(cands) == 1, 'view_shape: %d profiles with the 1280x720 render size stub (need one)' % len(cands)
P = cands[0]
s = open(P).read()
m = re.search(r"    for w in \(0xbd401210,.*?0xaa108220 \| rd\):  # orr xN,x17,x16,lsl #32   width \| height << 32\n        emit\(w\)\n", s, re.S)
assert m, 'view_shape: render size stub changed upstream'
new = '''    for w in (0xbd401210,   # ldr s16,[x16,#0x10]      render scale
              0x1e202208,   # fcmp s16,#0.0
              0x5400028d,   # b.le orig                none written
              0xbd481212,   # ldr s18,[x16,#0x810]     view_shape.py: the screen's shape (width / height), 0 = the game's 16:9
              0x52802811,   # mov w17,#320
              0x1e220231,   # scvtf s17,w17
              0x1e300a31,   # fmul s17,s17,s16
              0x1e200231,   # fcvtns w17,s17           width / 4
              0x1e202248,   # fcmp s18,#0.0
              0x540000ad,   # b.le norm
              0x1e220231,   # scvtf s17,w17
              0x1e321a31,   # fdiv s17,s17,s18
              0x1e200230,   # fcvtns w16,s17           height / 4 = (width / 4) / shape
              0x14000005,   # b join
              0x52801690,   # norm: mov w16,#180
              0x1e220212,   # scvtf s18,w16
              0x1e300a52,   # fmul s18,s18,s16
              0x1e200250,   # fcvtns w16,s18           height / 4
              0x531e7631,   # join: lsl w17,w17,#2
              0x531e7610,   # lsl w16,w16,#2
              0xaa108220 | rd):  # orr xN,x17,x16,lsl #32   width | height << 32
        emit(w)
'''
s = s[:m.start()] + new + s[m.end():]
s = s.replace("ctx.render_scale = 3   #", "ctx.render_scale = 3   # view_shape.py: the height follows the screen's shape (state +0x810) when written;", 1)
open(P, 'w').write(s)
print('view_shape: render size stub takes the screen shape')

# ---- loader: DM_TALL_ASPECT into the state page (tall.py writes the same block; add it only once) ----
L = os.path.join(root, 'dm/host/loader.c')
s = open(L).read()
if 'dm_fps_state + 0x810' not in s:
    a = 'memcpy(dm_fps_state + 0x10, &sc, sizeof sc);'
    assert s.count(a) == 1, 'view_shape: render scale write moved upstream'
    s = s.replace(a, a + r'''
    {   // view_shape.py: the screen's shape (state +0x810 float width / height; 0 = the game's own), DM_TALL_ASPECT=<w/h> 1.3 to 1.77
        const char *x = getenv("DM_TALL_ASPECT"); float ta = 0;
        if (x && *x && strcmp(x, "0")) { char *end; float w = strtof(x, &end); if (end != x && !*end && w >= 1.3f && w < 1.77f) ta = w; else LOG("[RED] DM_TALL_ASPECT=%s: 1.3 to 1.77; keeping 16:9", x); }
        memcpy(dm_fps_state + 0x810, &ta, 4);
        if (ta > 0) LOG("screen shape %.3f for builds whose render size follows it (DM_TALL_ASPECT)", ta);
    }''')
    open(L, 'w').write(s)
    print('view_shape: DM_TALL_ASPECT added to the loader')

# ---- front end: DM_PICTURE_FILL=tall sets DM_TALL_ASPECT from the window, before the host reads it ----
F = os.path.join(root, 'dm/ios/Sources/front_ios.m')
s = open(F).read()
if 'view_shape.py' not in s:
    a = '    dm_cloud_saves_env();'
    assert s.count(a) == 1, 'view_shape: startGame moved upstream'
    s = s.replace(a, '''    {   // view_shape.py: Fill the screen -> Full screen (game's own view): the window's shape for a render size that follows it
        const char *pf = getenv("DM_PICTURE_FILL");
        if (pf && !strcmp(pf, "tall") && !getenv("DM_TALL_ASPECT")) {
            CGSize sz = self.view.window ? self.view.window.bounds.size : UIScreen.mainScreen.bounds.size; double r = MAX(sz.width, sz.height) / MAX(MIN(sz.width, sz.height), 1);
            char v[16]; if (r >= 1.3 && r < 1.77) snprintf(v, sizeof v, "%.3f", r); else strcpy(v, "0");
            setenv("DM_TALL_ASPECT", v, 1); fprintf(stderr, "front end: game's own view: window %.0fx%.0f points (%.3f:1) -> DM_TALL_ASPECT=%s\\n", sz.width, sz.height, r, v);
        }
    }
''' + a, 1)
    open(F, 'w').write(s)
    print('view_shape: front end sets the shape')

# ---- launcher: the option on the Fill the screen row (tall.py adds it too) ----
T = os.path.join(root, 'dm/games/settings.tsv')
t = open(T).read()
if 'tall=' not in t:
    a = '0=Fit (bars),zoom=Zoom to fill (cuts the sides),stretch=Stretch to fill'
    assert t.count(a) == 1, 'view_shape: run fill.py first'
    t = t.replace(a, a + ",tall=Full screen (game's own view; builds that have it)")
    open(T, 'w').write(t)
    print('view_shape: launcher option added')
