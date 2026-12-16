#!/usr/bin/env python3
# fill.py <nxnative checkout>: fill the whole iPhone / iPad screen with a 16:9 game picture, any game (no black bars), as a launcher setting:
#   DM_PICTURE_FILL=zoom     the picture keeps its shape and covers the screen: the sides past the screen are cut (on a 1.44:1 iPad about 9.5 % each side, HUD corners included)
#   DM_PICTURE_FILL=stretch  the picture is stretched to the screen's shape (on a 1.44:1 iPad 23 % taller): nothing is cut, shapes look squashed sideways
#   unset / 0                nxnative's own Fit (bars)
# Landscape on the device's own screen only: portrait, split (fold) layouts, the custom viewport and a TV keep Fit. The game still renders at its own size; only the
# present's output size changes (zoom: a larger drawable; stretch: a 16:9 drawable the layer stretches). Touches map onto the picture as it is shown.
import os, sys

root = sys.argv[1]
F = os.path.join(root, 'dm/ios/Sources/front_ios.m')
s = open(F).read()

def sub(a, b, n=1):
    global s
    assert s.count(a) == n, 'front_ios.m changed upstream: ' + a[:70]
    s = s.replace(a, b)

# the mode, read at each layout (the launcher and the in-game menu may change the environment)
sub('@interface DmGameView : UIView\n', r'''static CGFloat g_picture_aspect;   // fill.py: defined below
static int picture_fill(void) {   // fill.py: DM_PICTURE_FILL, 1 zoom, 2 stretch, 0 Fit
    const char *e = getenv("DM_PICTURE_FILL");
    return !e ? 0 : !strcmp(e, "zoom") ? 1 : !strcmp(e, "stretch") ? 2 : 0;
}
@interface DmGameView : UIView
''')
# stretch: a drawable of the picture's own shape, which the layer (contentsGravity resize) stretches over the view
sub('''    CGSize px = CGSizeMake(self.bounds.size.width * l.contentsScale, self.bounds.size.height * l.contentsScale);
''', '''    CGSize px = CGSizeMake(self.bounds.size.width * l.contentsScale, self.bounds.size.height * l.contentsScale);
    if (self.maxPixelWidth == 0 && picture_fill() == 2 && px.width > px.height && g_picture_aspect > 0) {   // fill.py: stretch
        px.height = floor(px.width / g_picture_aspect); l.contentsGravity = kCAGravityResize;
    }
''')
# the picture's rectangle: zoom covers the view, stretch is the view
sub('''    if (!onTV) self.game.frame = layout.game;
''', '''    if (!onTV && !layout.separated && !layout.customPicture && b.size.width > b.size.height && !CGRectIsEmpty(layout.game)) {   // fill.py: DM_PICTURE_FILL
        int fill = picture_fill();
        if (fill == 2) layout.game = b;
        else if (fill == 1) {
            CGFloat w = b.size.width, h = b.size.height;
            if (w / h > g_picture_aspect) h = w / g_picture_aspect; else w = h * g_picture_aspect;
            layout.game = CGRectMake(floor(CGRectGetMidX(b) - w / 2), floor(CGRectGetMidY(b) - h / 2), ceil(w), ceil(h));
        }
    }
    if (!onTV) self.game.frame = layout.game;
''')
open(F, 'w').write(s)

# the launcher row (dm/games/settings.tsv): Game section, iOS
T = os.path.join(root, 'dm/games/settings.tsv')
t = open(T).read()
row = 'DM_PICTURE_FILL\tchoice\t0=Fit (bars),zoom=Zoom to fill (cuts the sides),stretch=Stretch to fill\t0\tplatform:ios\tGame\tFill the screen\tZoom keeps shapes and cuts the sides; Stretch keeps everything and squashes shapes.\n'
anchor = next(l for l in t.splitlines(True) if l.startswith('DM_VIEWPORT_CUSTOM\t'))
if 'DM_PICTURE_FILL\t' not in t: t = t.replace(anchor, row + anchor, 1)
open(T, 'w').write(t)
D = os.path.join(root, 'docs/env_switches.tsv')
if os.path.exists(D):
    d = open(D).read()
    if 'DM_PICTURE_FILL\t' not in d:
        a = next((l for l in d.splitlines(True) if l.startswith('DM_RUMBLE_MIN\t')), None)
        r = 'DM_PICTURE_FILL\tplayer\t`zoom` covers the landscape screen with the picture (its sides cut) or `stretch` stretches it to the screen shape; unset: Fit (`front_ios.m`, our fill.py)\n'
        d = d.replace(a, r + a, 1) if a else d + r
        open(D, 'w').write(d)
print('fill: DM_PICTURE_FILL (zoom / stretch) added, with its launcher row')
