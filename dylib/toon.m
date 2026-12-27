// TS3 Mac — filtre de rendu (cartoon) + correctif des tuiles de fin d'image.
//
// Ce que fait le jeu (relevé du 09/12, 1352x845, anticrénelage x4) : la scène, l'eau et l'interface sont dessinées dans
// UNE cible MSAA. Puis l'écran est traité en 24 tuiles de 256 px ; pour CHAQUE tuile le jeu résout toute la cible dans
// le drawable, copie tout le drawable, et redessine la tuile (shader « tonemap » = courbe gamma) dans la cible MSAA.
//   -> 24 résolutions + 24 copies + 24 passes complètes par image (~8 ms de GPU), et des jointures visibles si on filtre.
//
// tilefix=1 : une seule résolution + copie par série de tuiles (les tuiles ne se recouvrent pas : chacune lit sa zone,
//             intacte dans la première copie). La dernière résolution est faite par nous juste avant la présentation.
// tilefix=2 : en plus, les 24 passes de tuiles sont fusionnées en une seule (encodeur laissé ouvert).
// toon=N    : le filtre est dessiné dans la passe de la scène, juste avant le premier élément d'interface : il lit la
//             couleur courante (framebuffer fetch), la profondeur de la passe opaque (résolue par nous) et la copie de la scène.
// Raccourcis : Ctrl+Option+C style suivant (mémorisé), U relire toon.conf ; avec toondebug=1 : G vue de contrôle, L relevé de 3 images.
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <stdatomic.h>
#include "encstate.h"
#include "toon_shader.h"
#include "toon_presets.h"
#include "toon_fetch.h"

int gToon = 0, gTileFix = 0;
static FILE *sTL;
static void TL(const char *fmt, ...) {
    if (!sTL) sTL = fopen("/tmp/ts3_toon.log", "w");
    if (!sTL) return;
    va_list a; va_start(a, fmt); vfprintf(sTL, fmt, a); va_end(a); fputc('\n', sTL); fflush(sTL);
}
static _Atomic int sTrace; static _Atomic unsigned long sFrame, sPassNo; static FILE *sFL;
static void FLg(const char *fmt, ...) {
    if (!sFL) sFL = fopen("/tmp/ts3_toon_frames.log", "w");
    if (!sFL) return;
    va_list a; va_start(a, fmt); vfprintf(sFL, fmt, a); va_end(a); fputc('\n', sFL); fflush(sFL);
}

// ---------- signatures de shaders ----------
enum { PF_TONEMAP = 1, PF_UI = 2, PF_3D = 4 };
static char kSigKey, kTonemapKey, kFlagsKey;
static _Atomic unsigned long s3DFrame;
static NSString *sigOf(NSString *src) {
    static NSRegularExpression *re; static dispatch_once_t o;
    dispatch_once(&o, ^{ re = [NSRegularExpression regularExpressionWithPattern:@"texture(?:2d|cube|3d|2d_array|2d_ms)<[^>]*>\\s+(\\w+)\\s*\\[\\[\\s*texture\\((\\d+)\\)" options:0 error:nil]; });
    NSMutableArray *n = [NSMutableArray new];
    for (NSTextCheckingResult *m in [re matchesInString:src options:0 range:NSMakeRange(0, src.length)]) [n addObject:[src substringWithRange:[m rangeAtIndex:1]]];
    NSString *s = [NSString stringWithFormat:@"%@[%@]", [src containsString:@"fragment "] ? @"F" : @"V", [n componentsJoinedByString:@","]];
    if ([src containsString:@"GammaCurveValues"]) s = [s stringByAppendingString:@"+gamma"];
    return s;
}
static BOOL isTonemap(NSString *src) {
    return src.length < 4000 && [src containsString:@"GammaCurveValues"] && [src containsString:@"translucentTexture"]
        && [src containsString:@"u_xlat1.xyz / u_xlat0.xyz"] && ![src containsString:@"texture(1)"];
}
static BOOL isDepthFmt(MTLPixelFormat f) {
    return f == MTLPixelFormatDepth32Float || f == MTLPixelFormatDepth16Unorm || f == MTLPixelFormatDepth32Float_Stencil8 || f == MTLPixelFormatDepth24Unorm_Stencil8;
}
static int pipeFlags(id p) {
    static __thread TS3PipeSlot c[256];
    if (!p) return 0;
    const void *k = (__bridge const void *)p; unsigned long g = atomic_load_explicit(&gTS3PipeGen, memory_order_acquire);
    TS3PipeSlot *e = &c[((uintptr_t)k >> 4 ^ (uintptr_t)k >> 12) & 255];
    if (e->p == k && e->gen == g) return (int)e->v;
    e->v = (uint64_t)[objc_getAssociatedObject(p, &kFlagsKey) intValue]; e->p = k; e->gen = g; return (int)e->v;
}

// ---------- réglages ----------
static ToonParams sParams; static _Atomic int sPreset, sDebug;
static void loadParams(void) {
    int p = atomic_load(&sPreset); if (p < 0 || p >= kToonPresetCount) p = 0;
    ToonParams P = kToonPresets[p];
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/TS3MacFixes/toon.conf"];
    NSString *txt = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    static NSArray *names; if (!names) names = @[ @"line.force", @"line.epaisseur", @"line.silhouette", @"line.arete",
        @"nettete", @"vibrance", @"contraste", @"chaleur", @"paliers", @"occlusion", @"occlusion.rayon", @"-",
        @"contours.couleur", @"contours.couleur.seuil", @"saturation", @"lointain",
        @"noirblanc", @"sepia", @"vignette", @"fondu", @"halo", @"halo.seuil", @"halo.rayon" ];
    for (NSString *line in [txt componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSArray *kv = [line componentsSeparatedByString:@"="]; if (kv.count != 2) continue;
        NSString *k = [kv[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSArray *pk = [k componentsSeparatedByString:@"."];
        if (pk.count >= 2 && [pk[0] intValue] > 0 && [pk[0] isEqualToString:[NSString stringWithFormat:@"%d", [pk[0] intValue]]]) {
            if ([pk[0] intValue] != p) continue;
            k = [k substringFromIndex:[pk[0] length] + 1];
        }
        NSUInteger i = [names indexOfObject:k];
        if (i != NSNotFound && i != 11) ((float *)&P)[i] = [kv[1] floatValue];
    }
    sParams = P;
    TL("style %d (%s) : contours %.2f netteté %.2f vibrance %.2f contraste %.2f chaleur %.2f paliers %.0f occlusion %.2f",
       p, kToonPresetNames[p], P.line[0], P.grade[0], P.grade[1], P.grade[2], P.grade[3], P.misc[0], P.misc[1]);
}
// La bibliothèque s'exécute dans le jeu, sans accès au bundle du Fixer.
static NSString *filterSpeech(int index) {
    NSString *code = [[NSLocale.preferredLanguages.firstObject ?: @"en" componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"-_"]] firstObject].lowercaseString;
    if ([code isEqualToString:@"no"] || [code isEqualToString:@"nn"]) code = @"nb";
    NSDictionary *names = @{
        @"de": @[@"Originalfarben", @"HD", @"Lebendig", @"Comic", @"Schwarz-Weiß", @"Sepia", @"Sanftes Leuchten", @"Einstellungen neu geladen"],
        @"es": @[@"Colores originales", @"HD", @"Vivo", @"Dibujos animados", @"Blanco y negro", @"Sepia", @"Resplandor suave", @"Ajustes recargados"],
        @"it": @[@"Colori originali", @"HD", @"Vivace", @"Fumetto", @"Bianco e nero", @"Seppia", @"Bagliore tenue", @"Impostazioni ricaricate"],
        @"pt": @[@"Cores originais", @"HD", @"Vívido", @"Desenho", @"Preto e branco", @"Sépia", @"Brilho suave", @"Ajustes recarregados"],
        @"nl": @[@"Originele kleuren", @"HD", @"Levendig", @"Strip", @"Zwart-wit", @"Sepia", @"Zachte gloed", @"Instellingen herladen"],
        @"da": @[@"Originale farver", @"HD", @"Levende", @"Tegneserie", @"Sort-hvid", @"Sepia", @"Blød glød", @"Indstillinger genindlæst"],
        @"fi": @[@"Alkuperäiset värit", @"HD", @"Eloisa", @"Sarjakuva", @"Mustavalkoinen", @"Seepia", @"Pehmeä hohde", @"Asetukset ladattu uudelleen"],
        @"nb": @[@"Originale farger", @"HD", @"Levende", @"Tegneserie", @"Svart-hvitt", @"Sepia", @"Myk glød", @"Innstillinger lastet på nytt"],
        @"sv": @[@"Originalfärger", @"HD", @"Livfull", @"Tecknat", @"Svartvitt", @"Sepia", @"Mjuk glöd", @"Inställningarna har lästs in igen"],
        @"pl": @[@"Oryginalne kolory", @"HD", @"Żywe barwy", @"Kreskówka", @"Czerń i biel", @"Sepia", @"Delikatna poświata", @"Wczytano ustawienia"],
        @"cs": @[@"Původní barvy", @"HD", @"Živé barvy", @"Kreslený", @"Černobílý", @"Sépie", @"Jemná záře", @"Nastavení znovu načteno"],
        @"hu": @[@"Eredeti színek", @"HD", @"Élénk", @"Rajzfilm", @"Fekete-fehér", @"Szépia", @"Lágy ragyogás", @"Beállítások újratöltve"],
        @"el": @[@"Αρχικά χρώματα", @"HD", @"Ζωντανό", @"Κινούμενα σχέδια", @"Ασπρόμαυρο", @"Σέπια", @"Απαλή λάμψη", @"Οι ρυθμίσεις φορτώθηκαν ξανά"],
        @"ru": @[@"Исходные цвета", @"HD", @"Яркий", @"Мультфильм", @"Чёрно-белый", @"Сепия", @"Мягкое свечение", @"Настройки обновлены"],
    };
    NSArray *row = names[code];
    if (row && index < (int)row.count) return row[index];
    BOOL fr = [code isEqualToString:@"fr"];
    if (index == kToonPresetCount) return fr ? @"réglages relus" : @"settings reloaded";
    return [NSString stringWithUTF8String:(fr ? kToonPresetNames : kToonPresetNamesEN)[index]];
}
static NSString *stylePath(void) { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/TS3MacFixes/colors.conf"]; }
static int savedStyle(void) {
    NSString *t = [NSString stringWithContentsOfFile:stylePath() encoding:NSUTF8StringEncoding error:nil];
    int v = -1; if (t && sscanf(t.UTF8String, "style=%d", &v) == 1 && v >= 0 && v < kToonPresetCount) return v;
    return -1;
}
static void saveStyle(int p) { [[NSString stringWithFormat:@"style=%d\n", p] writeToFile:stylePath() atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
int gToonDebug = 0;   // toondebug=1 : touches G (vue de contrôle) et L (relevé), relevés automatiques
static void say(NSString *t) { NSTask *x = [NSTask new]; x.launchPath = @"/usr/bin/say"; x.arguments = @[ t ]; @try { [x launch]; } @catch (...) {} }

// ---------- état de l'image en cours (le jeu rend sur un seul thread) ----------
static id<MTLDevice> sDev;
static id<MTLTexture> sMainMS;        // cible MSAA principale (passe qui efface la profondeur)
static id<MTLTexture> sDepthRes;      // profondeur de la passe opaque, résolue par nous
static NSMapTable *sResolves;  // texture MSAA du jeu -> notre texture de résolution
static id<MTLTexture> sSceneCopy;     // couleur résolue en même temps que la profondeur
static BOOL sHas3D, sToonDone;
static unsigned long sToonDraws, sSkippedResolves, sMerged, sFlushResolves;
// tuiles
static BOOL sValid;                   // depuis la dernière vraie copie : seulement des dessins « tonemap » sur la cible principale
static id<MTLTexture> sTileR;         // texture résolue (drawable) de la série en cours
static BOOL sPending;                 // une résolution sautée reste due avant présentation
static BOOL sSkipBlit;                // le prochain encodeur de copie est celui de la série (copie à sauter)
static id sDeferred, sDeferredCB;     // encodeur de tuiles laissé ouvert, et son tampon
static id<MTLCommandQueue> sDummyQ;
static char kDummyKey;   // tampons et encodeurs de copie leurres ; les encodeurs de rendu utilisent TS3EncState
static TS3EncRef newState(id e) { return gTS3DrawHooks ? TS3EncGet(e) : TS3EncFresh(e); }

// ---------- originaux ----------
typedef id (*newTex_t)(id, SEL, MTLTextureDescriptor *);            static newTex_t o_newTex;
typedef id (*libSrc_t)(id, SEL, NSString *, MTLCompileOptions *, NSError **); static libSrc_t o_libSrc;
typedef void (*libSrcAsync_t)(id, SEL, NSString *, MTLCompileOptions *, MTLNewLibraryCompletionHandler); static libSrcAsync_t o_libSrcAsync;
typedef id (*newFn_t)(id, SEL, NSString *);                        static newFn_t o_newFn;
typedef id (*newPipe_t)(id, SEL, MTLRenderPipelineDescriptor *, NSError **); static newPipe_t o_newPipe;
typedef void (*newPipeAsync_t)(id, SEL, MTLRenderPipelineDescriptor *, MTLNewRenderPipelineStateCompletionHandler); static newPipeAsync_t o_newPipeAsync;
typedef id (*newPipeRefl_t)(id, SEL, MTLRenderPipelineDescriptor *, MTLPipelineOption, MTLAutoreleasedRenderPipelineReflection *, NSError **); static newPipeRefl_t o_newPipeRefl;
typedef id (*newEnc_t)(id, SEL, MTLRenderPassDescriptor *);        static newEnc_t o_newEnc;
typedef id (*newBlit_t)(id, SEL);                                  static newBlit_t o_newBlit, o_newCompute;
typedef void (*voidSel_t)(id, SEL);                                static voidSel_t o_endEnc, o_commit, o_endBlit;
typedef void (*present_t)(id, SEL, id);                            static present_t o_present;
typedef void (*setPipe_t)(id, SEL, id);                            static setPipe_t o_setPipe, o_setDSS;
typedef void (*setCull_t)(id, SEL, MTLCullMode);                   static setCull_t o_setCull;
typedef void (*setVP_t)(id, SEL, MTLViewport);                     static setVP_t o_setVP;
typedef void (*setSc_t)(id, SEL, MTLScissorRect);                  static setSc_t o_setSc;
typedef void (*copyT_t)(id, SEL, id, NSUInteger, NSUInteger, MTLOrigin, MTLSize, id, NSUInteger, NSUInteger, MTLOrigin); static copyT_t o_copyT;
typedef void (*copyT2_t)(id, SEL, id, id);                         static copyT2_t o_copyT2;

// ---------- textures de profondeur lisibles ----------
static id my_newTex(id self, SEL c, MTLTextureDescriptor *d) {
    if (d && isDepthFmt(d.pixelFormat) && (d.usage & MTLTextureUsageRenderTarget) && d.width != d.height) {
        MTLTextureDescriptor *n = [d copy];
        n.usage |= MTLTextureUsageShaderRead;
        if (n.storageMode == MTLStorageModeMemoryless) n.storageMode = MTLStorageModePrivate;
        return o_newTex(self, c, n);
    }
    return o_newTex(self, c, d);
}

// ---------- shaders : marquage (le tonemap du jeu n'est plus remplacé) ----------
static void markLib(id lib, NSString *src) {
    if (!lib) return;
    objc_setAssociatedObject(lib, &kSigKey, sigOf(src), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (isTonemap(src)) { objc_setAssociatedObject(lib, &kTonemapKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); TL("shader des tuiles repéré"); }
}
static id my_libSrc(id self, SEL c, NSString *src, MTLCompileOptions *opt, NSError **err) {
    id lib = o_libSrc(self, c, src, opt, err); markLib(lib, src); return lib;
}
static void my_libSrcAsync(id self, SEL c, NSString *src, MTLCompileOptions *opt, MTLNewLibraryCompletionHandler h) {
    MTLNewLibraryCompletionHandler hc = [h copy];
    o_libSrcAsync(self, c, src, opt, ^(id<MTLLibrary> lib, NSError *e) { markLib(lib, src); hc(lib, e); });
}
static id my_newFn(id self, SEL c, NSString *name) {
    id f = o_newFn(self, c, name);
    if (f) {
        id sg = objc_getAssociatedObject(self, &kSigKey); if (sg) objc_setAssociatedObject(f, &kSigKey, sg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (objc_getAssociatedObject(self, &kTonemapKey)) objc_setAssociatedObject(f, &kTonemapKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return f;
}
static void markPipeFrom(id p, id vf, id ff, MTLPixelFormat fmt, BOOL blend, NSUInteger ms) {
    if (!p) return;
    NSString *v = objc_getAssociatedObject(vf, &kSigKey), *f = objc_getAssociatedObject(ff, &kSigKey);
    NSString *sig = [NSString stringWithFormat:@"%@ %@ out=%lu blend=%d ms=%lu", v ?: @"V?", f ?: @"F?", (unsigned long)fmt, blend, (unsigned long)ms];
    objc_setAssociatedObject(p, &kSigKey, sig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    int fl = 0;
    if (objc_getAssociatedObject(ff, &kTonemapKey)) fl |= PF_TONEMAP;
    if ([f containsString:@"texMap"] && [f containsString:@"+gamma"]) fl |= PF_UI;
    if ([f containsString:@"ShadowMainMap"] || [f containsString:@"DiffuseMap"]) fl |= PF_3D;
    objc_setAssociatedObject(p, &kFlagsKey, @(fl), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    atomic_fetch_add(&gTS3PipeGen, 1);
}
static void markPipe(id p, MTLRenderPipelineDescriptor *d) {
    if (p) markPipeFrom(p, d.vertexFunction, d.fragmentFunction, d.colorAttachments[0].pixelFormat, d.colorAttachments[0].blendingEnabled, d.rasterSampleCount);
}
static id my_newPipe(id self, SEL c, MTLRenderPipelineDescriptor *d, NSError **e) { id p = o_newPipe(self, c, d, e); markPipe(p, d); return p; }
static void my_newPipeAsync(id self, SEL c, MTLRenderPipelineDescriptor *d, MTLNewRenderPipelineStateCompletionHandler h) {
    id vf = d.vertexFunction, ff = d.fragmentFunction; MTLPixelFormat fmt = d.colorAttachments[0].pixelFormat;
    BOOL bl = d.colorAttachments[0].blendingEnabled; NSUInteger ms = d.rasterSampleCount;
    MTLNewRenderPipelineStateCompletionHandler hc = [h copy];
    o_newPipeAsync(self, c, d, ^(id<MTLRenderPipelineState> p, NSError *e) { markPipeFrom(p, vf, ff, fmt, bl, ms); hc(p, e); });
}
static id my_newPipeRefl(id self, SEL c, MTLRenderPipelineDescriptor *d, MTLPipelineOption o, MTLAutoreleasedRenderPipelineReflection *r, NSError **e) {
    id p = o_newPipeRefl(self, c, d, o, r, e); markPipe(p, d); return p;
}

// ---------- tuiles : encodeurs leurres, fin différée, résolution due ----------
static id dummyRenderEncoder(void) {
    static id<MTLTexture> t; static MTLRenderPassDescriptor *rp;
    if (!t) {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:1 height:1 mipmapped:NO];
        td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
        t = o_newTex(sDev, @selector(newTextureWithDescriptor:), td);
        rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionDontCare; rp.colorAttachments[0].storeAction = MTLStoreActionDontCare;
    }
    id cb = [sDummyQ commandBuffer]; objc_setAssociatedObject(cb, &kDummyKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id e = o_newEnc(cb, @selector(renderCommandEncoderWithDescriptor:), rp);
    newState(e)->dummyCB = cb;   // garde le tampon en vie
    return e;
}
static id dummyBlitEncoder(void) {
    id cb = [sDummyQ commandBuffer]; objc_setAssociatedObject(cb, &kDummyKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id e = o_newBlit(cb, @selector(blitCommandEncoder));
    objc_setAssociatedObject(e, &kDummyKey, cb, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return e;
}
static BOOL isDummy(id e) { return objc_getAssociatedObject(e, &kDummyKey) != nil; }
// termine l'encodeur différé et fait la résolution due, sur le tampon du jeu
static void flushTiles(id cb) {
    if (sDeferred) { id e = sDeferred; sDeferred = nil; sDeferredCB = nil; o_endEnc(e, @selector(endEncoding)); }
    if (sPending && cb && sMainMS && sTileR) {
        sPending = NO;
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = sMainMS; rp.colorAttachments[0].loadAction = MTLLoadActionLoad;
        rp.colorAttachments[0].storeAction = MTLStoreActionStoreAndMultisampleResolve; rp.colorAttachments[0].resolveTexture = sTileR;
        id e = o_newEnc(cb, @selector(renderCommandEncoderWithDescriptor:), rp);
        o_endEnc(e, @selector(endEncoding));
        sFlushResolves++;
        if (sFlushResolves <= 3) TL("résolution finale faite par nous (%lu) sur %p", sFlushResolves, cb);
    }
    sPending = NO;
}

// ---------- passes ----------
static id<MTLTexture> resolveFor(id<MTLTexture> z) {
    id<MTLTexture> r = [sResolves objectForKey:z];
    if (!r) {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:z.pixelFormat width:z.width height:z.height mipmapped:NO];
        td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
        r = o_newTex(sDev, @selector(newTextureWithDescriptor:), td);
        if (r) [sResolves setObject:r forKey:z];
        TL("texture de la scène : résolution %lux%lu créée : %s", (unsigned long)z.width, (unsigned long)z.height, r ? "oui" : "NON");
    }
    return r;
}
static void tracePass(id cb, MTLRenderPassDescriptor *d, id e, const char *note) {
    if (!atomic_load(&sTrace) || !e) return;
    unsigned long n = atomic_fetch_add(&sPassNo, 1);
    TS3EncGet(e)->pass = n;
    MTLRenderPassColorAttachmentDescriptor *a = d.colorAttachments[0]; id<MTLTexture> c0 = a.texture, z = d.depthAttachment.texture;
    FLg("PASSE %lu%s cb=%p | couleur %p %lux%lu fmt=%lu ms=%lu load=%lu store=%lu résolue=%p | profondeur %p ms=%lu load=%lu store=%lu",
        n, note, cb, c0, (unsigned long)c0.width, (unsigned long)c0.height, (unsigned long)c0.pixelFormat, (unsigned long)c0.sampleCount,
        (unsigned long)a.loadAction, (unsigned long)a.storeAction, a.resolveTexture, z, (unsigned long)z.sampleCount,
        (unsigned long)d.depthAttachment.loadAction, (unsigned long)d.depthAttachment.storeAction);
}
static id my_newEnc(id self, SEL c, MTLRenderPassDescriptor *d) {
    MTLRenderPassColorAttachmentDescriptor *a = d.colorAttachments[0];
    id<MTLTexture> c0 = a.texture, z = d.depthAttachment.texture;
    // cible MSAA résolue dans un drawable sans profondeur = la cible principale (même avant toute scène 3D, ex. chargement)
    if (!sMainMS && c0 && c0.sampleCount > 1 && a.resolveTexture && !z && a.loadAction == MTLLoadActionLoad) { sMainMS = c0; TL("cible principale repérée par sa série de tuiles : %p", c0); }
    BOOL main = sMainMS && c0 == sMainMS;
    if (gTileFix && main) {
        // résolution de la série de tuiles : sautée si rien d'autre que des tuiles n'a été dessiné depuis la copie
        if (a.resolveTexture && !z && a.loadAction == MTLLoadActionLoad && sValid && a.resolveTexture == sTileR) {
            sPending = YES; sSkipBlit = YES; sSkippedResolves++;
            if (sSkippedResolves <= 2) TL("résolution de tuile sautée (%lu)", sSkippedResolves);
            id e = dummyRenderEncoder(); tracePass(self, d, e, " [SAUTÉE]"); return e;
        }
        // passe de tuile suivante : on reprend l'encodeur resté ouvert
        if (gTileFix >= 2 && sDeferred && sDeferredCB == self && sValid && z && a.loadAction == MTLLoadActionLoad && !a.resolveTexture) {
            sMerged++; id e = sDeferred; sDeferred = nil; tracePass(self, d, e, " [FUSIONNÉE]"); return e;
        }
    }
    // une passe sur la cible principale n'a pas besoin de la résolution due (elle sera faite plus tard) ; les autres, si
    if (main) { if (sDeferred) { id de = sDeferred; sDeferred = nil; sDeferredCB = nil; o_endEnc(de, @selector(endEncoding)); } }
    else flushTiles(self);
    // passe opaque de la scène : profondeur effacée -> on la résout pour le filtre
    if (z && c0 && c0.sampleCount > 1 && z.sampleCount > 1 && z.width == c0.width && z.height == c0.height && d.depthAttachment.loadAction == MTLLoadActionClear
        && z.width >= 256 && (z.usage & MTLTextureUsageShaderRead)) {
        BOOL want = gToon > 0 && atomic_load(&sPreset) > 0;   // style « couleurs d'origine » : rien à résoudre
        id<MTLTexture> r = want ? resolveFor(z) : nil;
        sHas3D = NO;
        sSceneCopy = nil;
        if (r) {
            // Le jeu peut encore dessiner les Sims après cette passe. Garder la couleur
            // correspondant au Z pour détecter ces pixels juste avant l'interface.
            // Travailler sur une copie : le jeu peut réutiliser son descripteur.
            d = [d copy];
            a = d.colorAttachments[0];
            if (!a.resolveTexture && a.storeAction == MTLStoreActionStore) {
                sSceneCopy = resolveFor(c0);
                if (sSceneCopy) {
                    a.resolveTexture = sSceneCopy;
                    a.storeAction = MTLStoreActionStoreAndMultisampleResolve;
                }
            } else if (a.storeAction == MTLStoreActionStoreAndMultisampleResolve &&
                       (a.resolveTexture.usage & MTLTextureUsageShaderRead)) {
                sSceneCopy = a.resolveTexture;
            }
            MTLRenderPassDepthAttachmentDescriptor *da = d.depthAttachment;
            da.resolveTexture = r; da.depthResolveFilter = MTLMultisampleDepthResolveFilterSample0;
            MTLStoreAction s = da.storeAction;
            da.storeAction = (s == MTLStoreActionStore || s == MTLStoreActionStoreAndMultisampleResolve) ? MTLStoreActionStoreAndMultisampleResolve : MTLStoreActionMultisampleResolve;
            sDepthRes = r; sHas3D = YES;
        }
        sMainMS = c0; sValid = NO;
    }
    id e = o_newEnc(self, c, d);
    if (e) {
        TS3EncRef es = newState(e);
        if (c0 == sMainMS && sMainMS) {
            uint64_t info = 1 | ((uint64_t)(z ? z.pixelFormat : 0) << 8) | ((uint64_t)(d.stencilAttachment.texture ? d.stencilAttachment.texture.pixelFormat : 0) << 24);
            es->info = info; es->cb = self;
            if (a.resolveTexture && !z) sTileR = a.resolveTexture;   // vraie résolution : la copie va suivre
        }
        tracePass(self, d, e, "");
    }
    return e;
}
static void endDummy(id e, id<MTLCommandBuffer> cb, voidSel_t orig, SEL c) {
    orig(e, c); [cb commit];                        // tampon vide : rien n'est exécuté, mais la file se libère
}
static void my_endEnc(id self, SEL c) {
    TS3EncRef es = TS3EncGet(self);
    if (es->dummyCB) { endDummy(self, es->dummyCB, o_endEnc, c); return; }
    if (gTileFix >= 2 && (es->info & 1) && sValid && !es->nonTonemap && (es->info >> 8) != 0) {   // passe de tuile (avec profondeur)
        sDeferred = self; sDeferredCB = es->cb;
        return;                                     // laissé ouvert : la tuile suivante continuera dedans
    }
    o_endEnc(self, c);
}
static id my_newBlit(id self, SEL c) {
    if (sSkipBlit && gTileFix) { sSkipBlit = NO; id e = dummyBlitEncoder(); return e; }
    flushTiles(self);
    return o_newBlit(self, c);
}
static void my_endBlit(id self, SEL c) { if (isDummy(self)) { endDummy(self, objc_getAssociatedObject(self, &kDummyKey), o_endBlit, c); return; } o_endBlit(self, c); }
static id my_newCompute(id self, SEL c) { flushTiles(self); return o_newCompute(self, c); }
static void my_commit(id self, SEL c) { if (isDummy(self)) { o_commit(self, c); return; } if (sPending && sFlushResolves < 3) TL("commit avec résolution due"); flushTiles(self); o_commit(self, c); }

// ---------- copies ----------
static void noteCopy(id blit, id src, id dst) {
    if (isDummy(blit)) return;
    if (src == sTileR && sMainMS) sValid = YES;
    if (atomic_load(&sTrace)) FLg("COPIE %p (%lux%lu) -> %p", src, (unsigned long)((id<MTLTexture>)src).width, (unsigned long)((id<MTLTexture>)src).height, dst);
}
static void my_copyT(id self, SEL c, id src, NSUInteger ss, NSUInteger sl, MTLOrigin so, MTLSize sz, id dst, NSUInteger ds, NSUInteger dl, MTLOrigin dorg) {
    if (isDummy(self)) {
        if (src == sTileR) return;                  // copie redondante de la série : sautée
        TL("ANOMALIE : copie inattendue pendant une série de tuiles (%p -> %p), faite quand même", src, dst);
    }
    noteCopy(self, src, dst);
    o_copyT(self, c, src, ss, sl, so, sz, dst, ds, dl, dorg);
}
static void my_copyT2(id self, SEL c, id src, id dst) {
    if (isDummy(self) && src == sTileR) return;
    noteCopy(self, src, dst);
    o_copyT2(self, c, src, dst);
}

// ---------- filtre cartoon dans la passe de la scène ----------
static id<MTLLibrary> sToonLib; static NSMutableDictionary *sToonPipes; static id<MTLDepthStencilState> sNoDepth, sDefaultDSS;
static id<MTLTexture> sBlack;
static id toonPipe(uint64_t info, MTLPixelFormat colorFmt, NSUInteger ms) {
    NSString *k = [NSString stringWithFormat:@"%llx-%lu-%lu", info, (unsigned long)colorFmt, (unsigned long)ms];
    id p = sToonPipes[k];
    if (p) return p == (id)[NSNull null] ? nil : p;
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = [sToonLib newFunctionWithName:@"toonVS"]; pd.fragmentFunction = [sToonLib newFunctionWithName:@"toonFS"];
    pd.colorAttachments[0].pixelFormat = colorFmt; pd.rasterSampleCount = ms;
    pd.depthAttachmentPixelFormat = (MTLPixelFormat)((info >> 8) & 0xffff);
    pd.stencilAttachmentPixelFormat = (MTLPixelFormat)((info >> 24) & 0xffff);
    NSError *err = nil;
    p = o_newPipe(sDev, @selector(newRenderPipelineStateWithDescriptor:error:), pd, &err);
    TL("pipeline du filtre (couleur %lu, x%lu, profondeur %lu, stencil %lu) : %s", (unsigned long)colorFmt, (unsigned long)ms,
       (unsigned long)pd.depthAttachmentPixelFormat, (unsigned long)pd.stencilAttachmentPixelFormat, p ? "ok" : err.description.UTF8String);
    sToonPipes[k] = p ?: [NSNull null];
    return p;
}
static void drawToon(id enc) {
    id<MTLRenderCommandEncoder> e = enc;
    TS3EncRef es = TS3EncGet(enc); uint64_t info = es->info;
    id p = toonPipe(info, sMainMS.pixelFormat, sMainMS.sampleCount);
    if (!p || !sDepthRes) return;
    ToonParams P = sParams;
    if (atomic_load(&sDebug)) P.misc[0] = -1;
    BOOL copyOK = sSceneCopy && [(id<MTLTexture>)sSceneCopy width] == sMainMS.width && [(id<MTLTexture>)sSceneCopy height] == sMainMS.height;
    P.misc[3] = copyOK ? 2 : 0;
    o_setPipe(e, @selector(setRenderPipelineState:), p);
    o_setDSS(e, @selector(setDepthStencilState:), sNoDepth);
    o_setCull(e, @selector(setCullMode:), MTLCullModeNone);
    MTLViewport vp = { 0, 0, (double)sMainMS.width, (double)sMainMS.height, 0, 1 };
    o_setVP(e, @selector(setViewport:), vp);
    MTLScissorRect sr = { 0, 0, sMainMS.width, sMainMS.height };
    o_setSc(e, @selector(setScissorRect:), sr);
    [e setFragmentTexture:sDepthRes atIndex:14];
    [e setFragmentTexture:(copyOK ? sSceneCopy : sBlack) atIndex:15];
    [e setFragmentBytes:&P length:sizeof P atIndex:14];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    // remettre l'état du jeu
    o_setDSS(e, @selector(setDepthStencilState:), es->dss ?: sDefaultDSS);
    o_setCull(e, @selector(setCullMode:), es->cull);
    if (es->hasVP) vp = es->vp; o_setVP(e, @selector(setViewport:), vp);
    if (es->hasSc) sr = es->sc; else sr = (MTLScissorRect){ 0, 0, sMainMS.width, sMainMS.height };
    o_setSc(e, @selector(setScissorRect:), sr);
    if (sToonDraws++ < 3 || sToonDraws % 3000 == 0) TL("filtre dessiné avant l'interface (%lu) : profondeur %p, copie %s", sToonDraws, sDepthRes, copyOK ? "oui" : "non");
}
static void my_setPipe(id self, SEL c, id p) {
    TS3EncRef es = TS3EncGet(self);
    if (es->dummyCB) { o_setPipe(self, c, p); return; }
    int fl = pipeFlags(p);
    if (p && (es->info & 1)) {
        if (!(fl & PF_TONEMAP)) { sValid = NO; es->nonTonemap = YES; }
        if (gToon && atomic_load(&sPreset) > 0 && !sToonDone && sHas3D && (fl & PF_UI)) { sToonDone = YES; drawToon(self); }
    }
    if (p && !atomic_load(&s3DFrame) && (fl & PF_3D)) { atomic_store(&s3DFrame, atomic_load(&sFrame) + 1); TL("scène 3D vue à l'image %lu", atomic_load(&sFrame)); }
    if (atomic_load(&sTrace) && p) {
        if (es->pipeCnt < 40) { es->pipeCnt++;
            NSString *sg = objc_getAssociatedObject(p, &kSigKey);
            FLg("   [passe %lu] %s%s", es->pass, (fl & PF_TONEMAP) ? "TUILE " : "", sg.UTF8String ?: "?"); }
    }
    o_setPipe(self, c, p);
}
static void my_setDSS(id self, SEL c, id st) { TS3EncRef es = TS3EncGet(self); if (es->dss != st) es->dss = st; o_setDSS(self, c, st); }
static void my_setCull(id self, SEL c, MTLCullMode m) { TS3EncGet(self)->cull = m; o_setCull(self, c, m); }
static void my_setVP(id self, SEL c, MTLViewport v) { TS3EncRef es = TS3EncGet(self); es->vp = v; es->hasVP = YES; o_setVP(self, c, v); }
static void my_setSc(id self, SEL c, MTLScissorRect r) { TS3EncRef es = TS3EncGet(self); es->sc = r; es->hasSc = YES; o_setSc(self, c, r); }

// ---------- fin d'image ----------
static void my_present(id self, SEL c, id dr) {
    flushTiles(self);
    unsigned long f = atomic_fetch_add(&sFrame, 1);
    if (f % 3000 == 0 && f) TL("image %lu : résolutions sautées %lu, passes fusionnées %lu, résolutions finales %lu, filtre %lu",
                               f, sSkippedResolves, sMerged, sFlushResolves, sToonDraws);
    sSceneCopy = nil; sHas3D = NO; sToonDone = NO; sValid = NO; sSkipBlit = NO;
    int t = atomic_load(&sTrace);
    if (t) { FLg("==== PRÉSENTATION image %lu (drawable %p) ====", f, dr); atomic_store(&sTrace, t - 1); if (t == 1) FLg("==== fin du relevé ====\n"); }
    else { unsigned long s3 = atomic_load(&s3DFrame);
        if (gToonDebug && s3 && (f == s3 + 900 || f == s3 + 7200)) { atomic_store(&sTrace, 3); atomic_store(&sPassNo, 0); FLg("==== relevé automatique EN JEU à l'image %lu ====", f); } }
    o_present(self, c, dr);
}

static void swz(Class c, SEL s, IMP n, IMP *o) {
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) { TL("hook absent : %s", sel_getName(s)); return; }
    *o = method_getImplementation(m); method_setImplementation(m, n);
}

void TS3ToonInit(void) {
    if (gToon <= 0 && gTileFix <= 0) return;
    { int sv = gToon > 0 ? savedStyle() : -1;
      atomic_store(&sPreset, sv >= 0 ? sv : (gToon > 0 && gToon < kToonPresetCount ? gToon : 0)); }
    TL("=== filtre de rendu : style %d, correctif des tuiles %d ===", atomic_load(&sPreset), gTileFix);
    loadParams();
    sResolves = [NSMapTable weakToStrongObjectsMapTable];
    sToonPipes = [NSMutableDictionary new];
    sDev = MTLCreateSystemDefaultDevice();
    sDummyQ = [sDev newCommandQueue];
    TL("framebuffer fetch (famille Apple 1) : %s", [sDev supportsFamily:MTLGPUFamilyApple1] ? "oui" : "NON");
    // Mac Intel : pas de framebuffer fetch, le filtre ne peut pas être dessiné -> aucun hook (sauf essai des tuiles)
    if (![sDev supportsFamily:MTLGPUFamilyApple1] && gTileFix <= 0) { TL("GPU sans framebuffer fetch : filtre désactivé"); return; }
    NSError *err = nil;
    // Le jeu (SDK ancien) a une version du langage par défaut trop vieille pour [[color(0)]] : on la fixe.
    { MTLLanguageVersion vs[] = { MTLLanguageVersion2_4, MTLLanguageVersion2_3 };
      for (int i = 0; i < 2 && !sToonLib; i++) { MTLCompileOptions *o = [MTLCompileOptions new]; o.languageVersion = vs[i]; err = nil;
        sToonLib = [sDev newLibraryWithSource:[NSString stringWithUTF8String:kToonFetchSrc] options:o error:&err]; } }
    TL("shader du filtre : %s", sToonLib ? "compilé" : err.description.UTF8String);
    { MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthCompareFunction = MTLCompareFunctionAlways; dd.depthWriteEnabled = NO;
      sNoDepth = [sDev newDepthStencilStateWithDescriptor:dd]; sDefaultDSS = [sDev newDepthStencilStateWithDescriptor:[MTLDepthStencilDescriptor new]]; }
    { MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:1 height:1 mipmapped:NO];
      sBlack = [sDev newTextureWithDescriptor:td]; uint32_t px = 0; [sBlack replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:&px bytesPerRow:4]; }
    Class dc = object_getClass(sDev);
    swz(dc, @selector(newTextureWithDescriptor:), (IMP)my_newTex, (IMP *)&o_newTex);
    swz(dc, @selector(newLibraryWithSource:options:error:), (IMP)my_libSrc, (IMP *)&o_libSrc);
    swz(dc, @selector(newLibraryWithSource:options:completionHandler:), (IMP)my_libSrcAsync, (IMP *)&o_libSrcAsync);
    swz(dc, @selector(newRenderPipelineStateWithDescriptor:error:), (IMP)my_newPipe, (IMP *)&o_newPipe);
    swz(dc, @selector(newRenderPipelineStateWithDescriptor:completionHandler:), (IMP)my_newPipeAsync, (IMP *)&o_newPipeAsync);
    swz(dc, @selector(newRenderPipelineStateWithDescriptor:options:reflection:error:), (IMP)my_newPipeRefl, (IMP *)&o_newPipeRefl);
    id<MTLLibrary> lib = [sDev newLibraryWithSource:@"vertex float4 v(){return 0;}" options:nil error:nil];
    if (lib) swz(object_getClass(lib), @selector(newFunctionWithName:), (IMP)my_newFn, (IMP *)&o_newFn);
    id<MTLCommandQueue> q = [sDev newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:4 height:4 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = [sDev newTextureWithDescriptor:td];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp];
    Class ec = object_getClass(e); [e endEncoding];
    id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb2 blitCommandEncoder];
    Class bc = object_getClass(be); [be endEncoding];
    Class cbc = object_getClass(cb);
    swz(cbc, @selector(renderCommandEncoderWithDescriptor:), (IMP)my_newEnc, (IMP *)&o_newEnc);
    swz(cbc, @selector(blitCommandEncoder), (IMP)my_newBlit, (IMP *)&o_newBlit);
    swz(cbc, @selector(computeCommandEncoder), (IMP)my_newCompute, (IMP *)&o_newCompute);
    swz(cbc, @selector(commit), (IMP)my_commit, (IMP *)&o_commit);
    swz(cbc, @selector(presentDrawable:), (IMP)my_present, (IMP *)&o_present);
    swz(ec, @selector(endEncoding), (IMP)my_endEnc, (IMP *)&o_endEnc);
    swz(ec, @selector(setRenderPipelineState:), (IMP)my_setPipe, (IMP *)&o_setPipe);
    swz(ec, @selector(setDepthStencilState:), (IMP)my_setDSS, (IMP *)&o_setDSS);
    swz(ec, @selector(setCullMode:), (IMP)my_setCull, (IMP *)&o_setCull);
    swz(ec, @selector(setViewport:), (IMP)my_setVP, (IMP *)&o_setVP);
    swz(ec, @selector(setScissorRect:), (IMP)my_setSc, (IMP *)&o_setSc);
    swz(bc, @selector(copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:), (IMP)my_copyT, (IMP *)&o_copyT);
    swz(bc, @selector(copyFromTexture:toTexture:), (IMP)my_copyT2, (IMP *)&o_copyT2);
    swz(bc, @selector(endEncoding), (IMP)my_endBlit, (IMP *)&o_endBlit);
    TL("hooks installés");
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *ev) {
            NSEventModifierFlags f = ev.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
            if (!((f & NSEventModifierFlagControl) && (f & NSEventModifierFlagOption))) return ev;
            NSString *k = ev.charactersIgnoringModifiers.lowercaseString;
            if (gToon > 0 && [k isEqualToString:@"c"]) {
                int p = (atomic_load(&sPreset) + 1) % kToonPresetCount; atomic_store(&sPreset, p); loadParams(); saveStyle(p);
                say(filterSpeech(p)); return nil;
            }
            if (gToon > 0 && [k isEqualToString:@"u"]) { loadParams(); say(filterSpeech(kToonPresetCount)); return nil; }
            if (!gToonDebug) return ev;
            if ([k isEqualToString:@"g"]) { int d = !atomic_load(&sDebug); atomic_store(&sDebug, d); say(d ? @"vue de contrôle" : @"vue normale"); return nil; }
            if ([k isEqualToString:@"l"]) { atomic_store(&sPassNo, 0); FLg("==== relevé demandé (Ctrl+Option+L) ===="); atomic_store(&sTrace, 3); say(@"relevé"); return nil; }
            return ev;
        }];
    });
}
