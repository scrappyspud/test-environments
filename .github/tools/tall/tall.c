// tall.c: a taller view for one Switch 2 game build (main 76a489f3...), drawn "anamorphic": the game keeps its 16:9 targets, the scene cameras see a frustum of
// the screen's shape (same horizontal reach, more above and below) and the layout camera a canvas of the screen's shape, and the iOS front end stretches the
// 16:9 picture over the screen (DM_PICTURE_FILL=tall). Shapes come out right on the screen and no extra pixels are rendered.
// The camera facts (KTGL camera: +128 view rows, +192 projection rows, +256 view-projection rows, +328 vertical FOV in radians, +332 aspect, +344 bit 0
// orthographic; projection P[0][0] = cot(fov/2) / aspect, P[1][1] = cot(fov/2)) and the three sites come from the published reverse-engineering notes of the
// Recompia project for this build; this code is our own.
// Built with: clang -target aarch64-none-elf -O2 -mcmodel=tiny -ffreestanding -fno-stack-protector -ffixed-x18 -fno-builtin -fno-math-errno (tall.py does it).
// Every function takes the state page as its second argument. State (+0x810): float aspect (0 = off), int layout width, int layout height, then the cameras.
typedef unsigned long long u64; typedef unsigned u32;
struct tall { float aspect; int uiw, uih; u32 n_cam; u64 cams[8]; u32 fov_put[8]; u32 n_fix, n_fov, n_ui, n_build; };
#define ST(s) ((struct tall *)((char *)(s) + 0x810))
#define K169 1.77777778f
static inline float rdf(u64 a) { return *(volatile float *)a; }
static inline void wrf(u64 a, float v) { *(volatile float *)a = v; }
static inline u32 bits(float f) { union { float f; u32 u; } x = {f}; return x.u; }
static inline float fab(float x) { return x < 0 ? -x : x; }
static inline int close_to(float a, float b) { float d = a - b; return d < 0.02f && d > -0.02f; }

static double tan_d(double x) {   // |x| < 1.6: sin / cos by their series
    double x2 = x * x, s = x, c = 1, ts = x, tc = 1;
    for (int n = 1; n < 14; n++) { ts *= -x2 / ((2 * n) * (2 * n + 1)); tc *= -x2 / ((2 * n - 1) * (2 * n)); s += ts; c += tc; }
    return s / c;
}
static double atan_d(double y) {   // y >= 0
    int inv = y > 1; if (inv) y = 1 / y;
    for (int k = 0; k < 3; k++) y = y / (1 + __builtin_sqrt(1 + y * y));   // atan(y) = 2 atan(y / (1 + sqrt(1 + y^2))): 8x after three halvings
    double y2 = y * y, t = y, r = y;
    for (int n = 1; n < 12; n++) { t *= -y2; r += t / (2 * n + 1); }
    r *= 8;
    return inv ? 1.5707963267948966 - r : r;
}

static int cam_index(struct tall *t, u64 cam) { for (int i = 0; i < 8; i++) if (t->cams[i] == cam) return i; return -1; }

// The camera's own FOV and aspect, so the game's next projection build is of the screen's shape: tan(fov'/2) = tan(fov/2) * (16/9) / aspect keeps P[0][0]
static void taller_fields(struct tall *t, u64 cam) {
    int i = cam_index(t, cam);
    if (i < 0 || (*(volatile u32 *)(cam + 344) & 1)) return;
    float a = rdf(cam + 332), f = rdf(cam + 328);
    if (close_to(a, t->aspect) && bits(f) == t->fov_put[i]) return;   // ours already
    if (!close_to(a, K169) && !close_to(a, t->aspect)) return;         // another shape: the game's
    if (!(f > 0.05f && f < 3.0f)) return;
    float nf = (float)(2 * atan_d(tan_d(f * 0.5) * (double)K169 / t->aspect));
    wrf(cam + 328, nf); wrf(cam + 332, t->aspect);
    t->fov_put[i] = bits(nf); t->n_fov++;
}

// mid hook where the camera's view-projection goes to the render view (x20 = the camera): this frame's matrices made taller at once (P[1][1] = |P[0][0]| x aspect,
// the view-projection's second column again), and the camera remembered so its next build is taller at the source
void tall_cam_submit(u64 cam, void *s) {
    struct tall *t = ST(s);
    if (!(t->aspect > 1.2f && t->aspect < 1.77f) || !cam) return;
    if (cam_index(t, cam) < 0) { for (int i = 0; i < 8; i++) if (!t->cams[i]) { t->cams[i] = cam; t->n_cam++; break; } }
    float *P = (float *)(cam + 192); const float *V = (const float *)(cam + 128); float *VP = (float *)(cam + 256);
    float p00 = P[0], p11 = P[5];
    if (fab(p00) > 1e-6f && fab(p11) > 1e-6f) {
        float own = fab(p11 / p00);
        if (!close_to(own, t->aspect) && close_to(own, K169)) {
            P[5] = p11 < 0 ? -fab(p00) * t->aspect : fab(p00) * t->aspect;
            for (int i = 0; i < 4; i++) { float sum = 0; for (int k = 0; k < 4; k++) sum += P[4 * k + 1] * V[4 * i + k]; VP[4 * i + 1] = sum; }
            t->n_fix++;
        }
    }
    taller_fields(t, cam);
}

// mid hook in the projection builder after its prologue (x0 = the camera): a remembered scene camera is made taller before P is computed
void tall_proj_build(u64 cam, void *s) {
    struct tall *t = ST(s);
    if (!(t->aspect > 1.2f && t->aspect < 1.77f) || !cam || cam_index(t, cam) < 0) return;
    t->n_build++; taller_fields(t, cam);
}

// mid hook in the layout camera (x2 = int[2] canvas size): the 1920x1080 canvas becomes the screen's shape (1920 x H); returns the x2 to use
u64 tall_ui_camera(u64 size, void *s) {
    struct tall *t = ST(s);
    if (!(t->aspect > 1.2f && t->aspect < 1.77f) || !size) return size;
    const int *z = (const int *)size;
    if (z[0] != 1920 || z[1] != 1080) return size;
    t->n_ui++;
    return (u64)&t->uiw;
}
