// Diagnostic des tampons de constantes (flash rouge des gros lots).
// Hypothèse : au dézoom le jeu fait ~100 000 dessins/s ; si son tampon circulaire de constantes
// fait le tour avant que le GPU ait fini l'image, des objets lisent les matrices d'un autre -> triangles étirés.
// Conf bufdiag=1. Journal /tmp/ts3_bufdiag.log toutes les 2 s.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>

int gBufDiag = 0;
static FILE *sL;
static void BL(const char *fmt, ...) {
    if (!sL) sL = fopen("/tmp/ts3_bufdiag.log", "w");
    if (sL) { va_list a; va_start(a, fmt); vfprintf(sL, fmt, a); va_end(a); fputc('\n', sL); fflush(sL); }
}

typedef struct {
    void *buf; NSUInteger len, storage;
    unsigned long binds, wraps;          // liaisons ; retours en arrière de l'offset (tour du tampon)
    NSUInteger lastOff, maxOff, minOff;
    unsigned long bindsFrame, maxBindsFrame; // liaisons dans l'image en cours / max par image
    unsigned long wrapsFrame, maxWrapsFrame;
    NSUInteger spanFrame, maxSpanFrame;  // octets parcourus dans l'image (offsets croissants cumulés)
} BufStat;
#define NB 512
static BufStat sB[NB]; static int sNB;
static os_unfair_lock sLk = OS_UNFAIR_LOCK_INIT;
static _Atomic unsigned long sFrames, sBytesCalls, sBytesTotal, sCmdBufs, sInFlightMax;
static _Atomic long sInFlight;

static BufStat *statFor(id<MTLBuffer> b) {
    void *k = (__bridge void *)b;
    for (int i = 0; i < sNB; i++) if (sB[i].buf == k) return &sB[i];
    if (sNB >= NB) return NULL;
    BufStat *s = &sB[sNB++]; memset(s, 0, sizeof *s);
    s->buf = k; s->len = b.length; s->storage = b.storageMode; s->minOff = NSUIntegerMax;
    return s;
}
static void noteBind(id<MTLBuffer> b, NSUInteger off) {
    if (!b) return;
    os_unfair_lock_lock(&sLk);
    BufStat *s = statFor(b);
    if (s) {
        s->binds++; s->bindsFrame++;
        if (s->binds > 1 && off + 4096 < s->lastOff) { s->wraps++; s->wrapsFrame++; }   // l'offset revient au début
        else if (s->binds > 1 && off > s->lastOff) s->spanFrame += off - s->lastOff;
        s->lastOff = off;
        if (off > s->maxOff) s->maxOff = off;
        if (off < s->minOff) s->minOff = off;
    }
    os_unfair_lock_unlock(&sLk);
}
static void endFrame(void) {
    os_unfair_lock_lock(&sLk);
    for (int i = 0; i < sNB; i++) { BufStat *s = &sB[i];
        if (s->bindsFrame > s->maxBindsFrame) s->maxBindsFrame = s->bindsFrame;
        if (s->wrapsFrame > s->maxWrapsFrame) s->maxWrapsFrame = s->wrapsFrame;
        if (s->spanFrame > s->maxSpanFrame) s->maxSpanFrame = s->spanFrame;
        s->bindsFrame = s->wrapsFrame = 0; s->spanFrame = 0; }
    os_unfair_lock_unlock(&sLk);
    atomic_fetch_add(&sFrames, 1);
}

#define HOOKBUF(name) \
typedef void (*name##_t)(id, SEL, id, NSUInteger, NSUInteger); static name##_t o_##name; \
static void my_##name(id s, SEL c, id b, NSUInteger off, NSUInteger idx) { noteBind(b, off); o_##name(s, c, b, off, idx); }
HOOKBUF(svb) HOOKBUF(sfb)
// setVertexBufferOffset:atIndex: -> on ne connaît pas le tampon : on garde le dernier lié par encodeur/index
static char kVB[31], kFB[31];
typedef void (*svbo_t)(id, SEL, NSUInteger, NSUInteger); static svbo_t o_svbo, o_sfbo;
static void my_svb2(id s, SEL c, id b, NSUInteger off, NSUInteger idx) { if (idx < 31) objc_setAssociatedObject(s, &kVB[idx], b, OBJC_ASSOCIATION_ASSIGN); my_svb(s, c, b, off, idx); }
static void my_sfb2(id s, SEL c, id b, NSUInteger off, NSUInteger idx) { if (idx < 31) objc_setAssociatedObject(s, &kFB[idx], b, OBJC_ASSOCIATION_ASSIGN); my_sfb(s, c, b, off, idx); }
static void my_svbo(id s, SEL c, NSUInteger off, NSUInteger idx) { if (idx < 31) noteBind(objc_getAssociatedObject(s, &kVB[idx]), off); o_svbo(s, c, off, idx); }
static void my_sfbo(id s, SEL c, NSUInteger off, NSUInteger idx) { if (idx < 31) noteBind(objc_getAssociatedObject(s, &kFB[idx]), off); o_sfbo(s, c, off, idx); }
typedef void (*sbytes_t)(id, SEL, const void *, NSUInteger, NSUInteger); static sbytes_t o_svbytes, o_sfbytes;
static void my_svbytes(id s, SEL c, const void *p, NSUInteger l, NSUInteger i) { atomic_fetch_add(&sBytesCalls, 1); atomic_fetch_add(&sBytesTotal, l); o_svbytes(s, c, p, l, i); }
static void my_sfbytes(id s, SEL c, const void *p, NSUInteger l, NSUInteger i) { atomic_fetch_add(&sBytesCalls, 1); atomic_fetch_add(&sBytesTotal, l); o_sfbytes(s, c, p, l, i); }
// images : présentation d'un drawable ; command buffers en vol (soumis, pas finis)
typedef void (*present_t)(id, SEL, id); static present_t o_present;
static void my_present(id s, SEL c, id d) { endFrame(); o_present(s, c, d); }
typedef void (*commit_t)(id, SEL); static commit_t o_commit;
static void my_commit(id s, SEL c) {
    long n = atomic_fetch_add(&sInFlight, 1) + 1;
    if ((unsigned long)n > atomic_load(&sInFlightMax)) atomic_store(&sInFlightMax, n);
    atomic_fetch_add(&sCmdBufs, 1);
    [(id<MTLCommandBuffer>)s addCompletedHandler:^(id<MTLCommandBuffer> cb) { atomic_fetch_sub(&sInFlight, 1); }];
    o_commit(s, c);
}
// tampons créés (taille, stockage)
typedef id (*nbl_t)(id, SEL, NSUInteger, MTLResourceOptions); static nbl_t o_nbl;
typedef id (*nbb_t)(id, SEL, const void *, NSUInteger, MTLResourceOptions); static nbb_t o_nbb;
static _Atomic unsigned long sNewBufs;
static id my_nbl(id s, SEL c, NSUInteger l, MTLResourceOptions o) {
    id b = o_nbl(s, c, l, o); unsigned long n = atomic_fetch_add(&sNewBufs, 1);
    if (l >= (1u << 20) || n < 40) BL("[%.2f] newBuffer %lu octets options=0x%lx -> %p", CFAbsoluteTimeGetCurrent(), (unsigned long)l, (unsigned long)o, b);
    return b;
}
static id my_nbb(id s, SEL c, const void *p, NSUInteger l, MTLResourceOptions o) { atomic_fetch_add(&sNewBufs, 1); return o_nbb(s, c, p, l, o); }

static int cmpBinds(const void *a, const void *b) { const BufStat *x = a, *y = b; return x->binds < y->binds ? 1 : x->binds > y->binds ? -1 : 0; }
static void *reporter(void *u) {
    unsigned long lf = 0, lc = 0, lbc = 0, lbt = 0, lnb = 0;
    for (;;) { sleep(2);
        unsigned long f = atomic_load(&sFrames), c = atomic_load(&sCmdBufs), bc = atomic_load(&sBytesCalls), bt = atomic_load(&sBytesTotal), nb = atomic_load(&sNewBufs);
        BL("[%.0f] images=%lu cmdbufs=%lu en-vol-max=%lu setBytes=%lu (%lu Ko) nouveaux tampons=%lu", CFAbsoluteTimeGetCurrent(),
           f - lf, c - lc, atomic_exchange(&sInFlightMax, 0), bc - lbc, (bt - lbt) / 1024, nb - lnb);
        lf = f; lc = c; lbc = bc; lbt = bt; lnb = nb;
        BufStat top[8]; int n;
        os_unfair_lock_lock(&sLk);
        BufStat *cp = malloc(sizeof(BufStat) * sNB); memcpy(cp, sB, sizeof(BufStat) * sNB); n = sNB;
        for (int i = 0; i < sNB; i++) { sB[i].binds = sB[i].wraps = 0; sB[i].maxBindsFrame = sB[i].maxWrapsFrame = 0; sB[i].maxSpanFrame = 0; sB[i].maxOff = 0; sB[i].minOff = NSUIntegerMax; }
        os_unfair_lock_unlock(&sLk);
        qsort(cp, n, sizeof(BufStat), cmpBinds);
        int k = n < 8 ? n : 8; memcpy(top, cp, sizeof(BufStat) * k); free(cp);
        for (int i = 0; i < k && top[i].binds; i++)
            BL("   tampon %p %lu Ko stock=%lu : liaisons=%lu tours=%lu | par image max: liaisons=%lu tours=%lu parcours=%lu Ko | offsets %lu..%lu Ko",
               top[i].buf, (unsigned long)top[i].len / 1024, (unsigned long)top[i].storage, top[i].binds, top[i].wraps,
               top[i].maxBindsFrame, top[i].maxWrapsFrame, (unsigned long)top[i].maxSpanFrame / 1024,
               (unsigned long)(top[i].minOff == NSUIntegerMax ? 0 : top[i].minOff) / 1024, (unsigned long)top[i].maxOff / 1024);
    }
    return NULL;
}
static void swz(Class c, SEL s, IMP n, IMP *o) {
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) { BL("hook absent : %s", sel_getName(s)); return; }
    *o = method_getImplementation(m); method_setImplementation(m, n);
    BL("hook : %s sur %s", sel_getName(s), class_getName(c));
}
void TS3BufDiagInit(void) {
    if (!gBufDiag) return;
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    swz(object_getClass(dev), @selector(newBufferWithLength:options:), (IMP)my_nbl, (IMP *)&o_nbl);
    swz(object_getClass(dev), @selector(newBufferWithBytes:length:options:), (IMP)my_nbb, (IMP *)&o_nbb);
    id<MTLCommandQueue> q = [dev newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    Class cbc = object_getClass(cb);
    swz(cbc, @selector(presentDrawable:), (IMP)my_present, (IMP *)&o_present);
    swz(cbc, @selector(commit), (IMP)my_commit, (IMP *)&o_commit);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:4 height:4 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = [dev newTextureWithDescriptor:td];
    id<MTLRenderCommandEncoder> e = [[q commandBuffer] renderCommandEncoderWithDescriptor:rp];
    Class ec = object_getClass(e);
    swz(ec, @selector(setVertexBuffer:offset:atIndex:), (IMP)my_svb2, (IMP *)&o_svb);
    swz(ec, @selector(setFragmentBuffer:offset:atIndex:), (IMP)my_sfb2, (IMP *)&o_sfb);
    swz(ec, @selector(setVertexBufferOffset:atIndex:), (IMP)my_svbo, (IMP *)&o_svbo);
    swz(ec, @selector(setFragmentBufferOffset:atIndex:), (IMP)my_sfbo, (IMP *)&o_sfbo);
    swz(ec, @selector(setVertexBytes:length:atIndex:), (IMP)my_svbytes, (IMP *)&o_svbytes);
    swz(ec, @selector(setFragmentBytes:length:atIndex:), (IMP)my_sfbytes, (IMP *)&o_sfbytes);
    [e endEncoding];
    pthread_t th; pthread_create(&th, NULL, reporter, NULL); pthread_detach(th);
    BL("=== diagnostic tampons actif ===");
}
