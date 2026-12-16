// TS3 Mac Fixer — dylib pilotée par config. Lit ~/Library/Application Support/TS3MacFixes/ts3fixes.conf :
//   fullscreen= / resolution= / aniso=  (absente => activé) ; pacing= (absente => désactivé ;
//   l'ancien buffering=1 du triple buffering, supprimé, vaut pacing=1).
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <string.h>
#import <fcntl.h>
#import <objc/message.h>
#import <stdatomic.h>
#import <unistd.h>
#import "fishhook.h"

static int gFull=1, gRes=1, gAniso=1, gPacing=-1, gLegacyBuf=0, gSS=0;  // supersampling off par défaut
static double gSSFactor=1.5;
extern void TS3MetalTraceEnable(void);
static int gMetalTrace=0;
extern int gDepthClamp,gLoadFix,gAudioDiag,gAudioFix,gAudioBuf,gClearFix,gAudioLP,gUpTrace,gMtlVal; extern void TS3UpTraceInit(void); extern int gBiasTrace,gBiasFix,gStencilFix; extern void TS3DepthBiasInit(void); extern int gDrawSkip,gSnowFix,gWinFix,gFrostGuard,gPaintFix; extern void TS3DrawSkipInit(void); extern char gAudioPrio[64]; extern void TS3LabInit(void);
static FILE*gLog; static void LG(const char*fmt,...){ if(!gLog)gLog=fopen("/tmp/ts3_gfx.log","a"); if(gLog){va_list a;va_start(a,fmt);vfprintf(gLog,fmt,a);va_end(a);fputc('\n',gLog);fflush(gLog);} }
static void readConf(void){
  const char*home=getenv("HOME"); if(!home) return;
  char path[2048];
  snprintf(path,sizeof(path),"%s/Library/Application Support/TS3MacFixes/ts3fixes.conf",home);
  FILE*f=fopen(path,"r"); if(!f) return;
  char line[256];
  while(fgets(line,sizeof(line),f)){
    if(strstr(line,"fullscreen=0")) gFull=0; else if(strstr(line,"fullscreen=1")) gFull=1;
    if(strstr(line,"resolution=0")) gRes=0; else if(strstr(line,"resolution=1")) gRes=1;
    if(strstr(line,"aniso=0")) gAniso=0; else if(strstr(line,"aniso=1")) gAniso=1;
    if(strstr(line,"buffering=1")) gLegacyBuf=1;   // ancien triple buffering -> calage des images
    { int v; if(sscanf(line,"pacing=%d",&v)==1) gPacing=v; }
    if(strstr(line,"ss=0")) gSS=0; else if(strstr(line,"ss=1")) gSS=1;
    { int v; if(sscanf(line,"loadfix=%d",&v)==1) gLoadFix=v; if(sscanf(line,"audiodiag=%d",&v)==1) gAudioDiag=v;
      if(sscanf(line,"audiofix=%d",&v)==1) gAudioFix=v; if(sscanf(line,"audiobuf=%d",&v)==1) gAudioBuf=v;
      if(sscanf(line,"clearfix=%d",&v)==1) gClearFix=v; if(sscanf(line,"audioprio=%63[^\n]",gAudioPrio)!=1 && strncmp(line,"audioprio=",10)==0) gAudioPrio[0]=0; extern char gBoost[128]; extern int gAudioRec, gAudioLP; if(sscanf(line,"audiolp=%d",&v)==1) gAudioLP=v; if(sscanf(line,"uptrace=%d",&v)==1) gUpTrace=v; if(sscanf(line,"mtlval=%d",&v)==1) gMtlVal=v; if(sscanf(line,"depthclamp=%d",&v)==1) gDepthClamp=v; if(sscanf(line,"biastrace=%d",&v)==1) gBiasTrace=v; if(sscanf(line,"biasfix=%d",&v)==1) gBiasFix=v; if(sscanf(line,"stencilfix=%d",&v)==1) gStencilFix=v; if(sscanf(line,"drawskip=%d",&v)==1) gDrawSkip=v; { extern int gRedBisect; if(sscanf(line,"redbisect=%d",&v)==1) gRedBisect=v; { extern int gRedFix; if(sscanf(line,"redfix=%d",&v)==1) gRedFix=v; } extern int gBufDiag; if(sscanf(line,"bufdiag=%d",&v)==1) gBufDiag=v; } if(sscanf(line,"snowfix=%d",&v)==1) gSnowFix=v; if(sscanf(line,"winfix=%d",&v)==1) gWinFix=v; if(sscanf(line,"frostguard=%d",&v)==1) gFrostGuard=v; if(sscanf(line,"paintfix=%d",&v)==1) gPaintFix=v; if(sscanf(line,"audiorec=%d",&v)==1) gAudioRec=v; if(sscanf(line,"boost=%127[^\n]",gBoost)!=1 && strncmp(line,"boost=",6)==0) gBoost[0]=0; }
    { extern int gToon, gTileFix, gToonDebug; int v; if(sscanf(line,"toon=%d",&v)==1) gToon=v; if(sscanf(line,"tilefix=%d",&v)==1) gTileFix=v; if(sscanf(line,"toondebug=%d",&v)==1) gToonDebug=v; }
    if(strstr(line,"metaltrace=0")) gMetalTrace=0; else if(strstr(line,"metaltrace=1")) gMetalTrace=1;
  }
  fclose(f);
}
// --- résolutions : pixel -> logique (+1728x1117) ---
static size_t(*o_W)(CGDisplayModeRef),(*o_H)(CGDisplayModeRef),(*o_PW)(CGDisplayModeRef),(*o_PH)(CGDisplayModeRef);
static void lo(CGDisplayModeRef m,size_t*w,size_t*h){size_t lw=o_W(m),lh=o_H(m); if(lw==1800&&lh==1169){lw=1728;lh=1117;} *w=lw;*h=lh;}
static size_t my_PW(CGDisplayModeRef m){size_t w,h;lo(m,&w,&h);return w;}
static size_t my_PH(CGDisplayModeRef m){size_t w,h;lo(m,&w,&h);return h;}
// --- plein écran : fenêtre TITRÉE couvrant l'écran, barre masquée ---
static BOOL gInFS=NO; static NSRect gSaved;
static void setButtons(NSWindow*w,BOOL hidden){
  @try{ [w standardWindowButton:NSWindowCloseButton].hidden=hidden;
        [w standardWindowButton:NSWindowMiniaturizeButton].hidden=hidden;
        [w standardWindowButton:NSWindowZoomButton].hidden=hidden; }@catch(...){}
}
static void goFull(NSWindow*w){ NSScreen*s=w.screen?:[NSScreen mainScreen]; gSaved=w.frame; gInFS=YES;
  [NSApp setPresentationOptions:NSApplicationPresentationHideDock|NSApplicationPresentationHideMenuBar];
  @try{ w.styleMask = w.styleMask | NSWindowStyleMaskFullSizeContentView;
        w.titlebarAppearsTransparent=YES; w.titleVisibility=NSWindowTitleHidden; }@catch(...){}
  setButtons(w,YES);
  [w setFrame:s.frame display:YES]; [w makeKeyAndOrderFront:nil]; }
static void goWin(NSWindow*w){ gInFS=NO; [NSApp setPresentationOptions:NSApplicationPresentationDefault];
  @try{ w.styleMask = w.styleMask & ~NSWindowStyleMaskFullSizeContentView;
        w.titlebarAppearsTransparent=NO; w.titleVisibility=NSWindowTitleVisible; }@catch(...){}
  setButtons(w,NO);
  [w setFrame:gSaved display:YES]; }
static void my_toggle(id self,SEL _cmd,id s){ if(!gInFS)goFull((NSWindow*)self); else goWin((NSWindow*)self); }
static void swz(const char*cls,SEL s,IMP ni){ Class c=objc_getClass(cls); if(!c)return; Method m=class_getInstanceMethod(c,s); if(!m)return; method_setImplementation(m,ni); }
static void swzc(Class c,SEL s,IMP ni){ if(!c)return; Method m=class_getInstanceMethod(c,s); if(!m)return; method_setImplementation(m,ni); }

// --- filtrage anisotrope : 16x sur les textures avec mipmaps (sols, routes, murs) ; celles qui n'en ont pas
// (interface, effets plein écran, cibles de rendu) ne changent pas. Monte aussi le réglage du jeu s'il est plus bas.
// Ombres : le jeu met compareFunction=Always (aucune comparaison) sur presque tous ses samplers ; seule une autre
// valeur que Never/Always désigne une vraie carte d'ombre (relevé en jeu : 1 sampler sur 27, Less).
static id(*o_newSampler)(id,SEL,id);
static atomic_int gAnSet,gAnRaise,gAnNoMip,gAnShadow,gAnOther,gAnAll;
static id my_newSampler(id self,SEL _cmd,id desc){
  @try{ MTLSamplerDescriptor*d=(MTLSamplerDescriptor*)desc; int n=atomic_fetch_add(&gAnAll,1)+1;
    unsigned long was=d.maxAnisotropy; const char*what;
    if(d.mipFilter==MTLSamplerMipFilterNotMipmapped){ atomic_fetch_add(&gAnNoMip,1); what="sans mipmaps, ignoré"; }
    else if(d.compareFunction!=MTLCompareFunctionNever && d.compareFunction!=MTLCompareFunctionAlways){ atomic_fetch_add(&gAnShadow,1); what="ombre, ignoré"; }
    else if(d.minFilter==MTLSamplerMinMagFilterLinear && was<16){ atomic_fetch_add(was>1?&gAnRaise:&gAnSet,1); d.maxAnisotropy=16; what="-> 16x"; }
    else { atomic_fetch_add(&gAnOther,1); what="inchangé"; }
    if(n<=64) LG("aniso: sampler %d min=%lu mag=%lu mip=%lu aniso=%lu comp=%lu adr=%lu/%lu lod=%.1f-%.1f %s",n,(unsigned long)d.minFilter,(unsigned long)d.magFilter,
      (unsigned long)d.mipFilter,was,(unsigned long)d.compareFunction,(unsigned long)d.sAddressMode,(unsigned long)d.tAddressMode,d.lodMinClamp,d.lodMaxClamp,what);
    if(n%10==0) LG("aniso: total %d : %d passés à 16x, %d montés depuis le réglage du jeu, %d sans mipmaps, %d d'ombre, %d inchangés",
      n,atomic_load(&gAnSet),atomic_load(&gAnRaise),atomic_load(&gAnNoMip),atomic_load(&gAnShadow),atomic_load(&gAnOther));
  }@catch(...){}
  return o_newSampler(self,_cmd,desc);
}
// --- images régulières : sur un écran à plus de 75 Hz (ProMotion 120 Hz, 144 Hz...), une image dure au
// moins un nombre entier de rafraîchissements (120 Hz -> 60 i/s, 144 Hz -> 72 i/s) au lieu d'alterner
// 1 et 2 rafraîchissements, ce qui saccade. Placé sous le filtre couleurs (installé avant lui).
static void(*o_presentP)(id,SEL,id);
static _Atomic double gPaceDur;
static __thread int tInPace;
static void paceUpdate(void){ dispatch_async(dispatch_get_main_queue(),^{
  NSScreen*s=NSApp.mainWindow.screen?:(NSApp.keyWindow.screen?:[NSScreen mainScreen]);
  NSInteger hz=0; if([s respondsToSelector:@selector(maximumFramesPerSecond)]) hz=s.maximumFramesPerSecond;
  double d=0; if(hz>75){ NSInteger k=(hz+74)/75; d=(double)k/(double)hz; }
  double old=atomic_exchange(&gPaceDur,d);
  if(old!=d) LG("pacing: écran %ld Hz -> %s",(long)hz,d>0?[[NSString stringWithFormat:@"%.0f i/s max, images régulières",1.0/d] UTF8String]:"rien à caler"); }); }
static void my_presentP(id self,SEL c,id dr){
  static atomic_int once=0;
  if(!atomic_exchange(&once,1)){ paceUpdate();
    dispatch_async(dispatch_get_main_queue(),^{ NSNotificationCenter*nc=[NSNotificationCenter defaultCenter];
      [nc addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil queue:nil usingBlock:^(NSNotification*n){ paceUpdate(); }];
      [nc addObserverForName:NSWindowDidChangeScreenNotification object:nil queue:nil usingBlock:^(NSNotification*n){ paceUpdate(); }]; }); }
  double d=atomic_load(&gPaceDur);
  if(d>0 && !tInPace){ tInPace=1;
    ((void(*)(id,SEL,id,CFTimeInterval))objc_msgSend)(self,@selector(presentDrawable:afterMinimumDuration:),dr,d);
    tInPace=0; return; }
  o_presentP(self,c,dr);
}
// --- supersampling : agrandit le drawable (rendu > écran, réduit par le calque) ---
static void(*o_setDS)(id,SEL,CGSize);
static void my_setDS(id self,SEL _cmd,CGSize s){ CGSize n=s; n.width=s.width*gSSFactor; n.height=s.height*gSSFactor;
  static int k=0; if(k++<3) LG("ss: drawable %.0fx%.0f -> %.0fx%.0f",s.width,s.height,n.width,n.height); o_setDS(self,_cmd,n); }

__attribute__((constructor)) static void init(void){
  readConf();
  if(gMtlVal){ setenv("MTL_DEBUG_LAYER","1",1); setenv("MTL_DEBUG_LAYER_ERROR_MODE","nslog",1);
    setenv("MTL_DEBUG_LAYER_WARNING_MODE","nslog",1); setenv("METAL_DEVICE_WRAPPER_TYPE","1",1);
    int fd=open("/tmp/ts3_metal_validation.log",O_WRONLY|O_CREAT|O_TRUNC,0644); if(fd>=0){ dup2(fd,2); close(fd);} }
  if(gPacing<0) gPacing=gLegacyBuf;
  LG("=== gfx init: full=%d res=%d aniso=%d pacing=%d ===",gFull,gRes,gAniso,gPacing);
  if(gRes){ o_W=(void*)CGDisplayModeGetWidth; o_H=(void*)CGDisplayModeGetHeight;
    struct rebinding rb[2]={{"CGDisplayModeGetPixelWidth",(void*)my_PW,(void**)&o_PW},{"CGDisplayModeGetPixelHeight",(void*)my_PH,(void**)&o_PH}};
    rebind_symbols(rb,2); }
  if(gFull){ swz("Sims4Window",@selector(toggleFullScreen:),(IMP)my_toggle); }
  if(gAniso){ id<MTLDevice> dev=MTLCreateSystemDefaultDevice();
    if(dev){ Class dc=object_getClass(dev); Method m=class_getInstanceMethod(dc,@selector(newSamplerStateWithDescriptor:));
      if(m){ o_newSampler=(id(*)(id,SEL,id))method_getImplementation(m); method_setImplementation(m,(IMP)my_newSampler); LG("aniso: hook sampler sur %s",class_getName(dc)); } } }
  if(gPacing){ id<MTLDevice> dev=MTLCreateSystemDefaultDevice(); id<MTLCommandBuffer> cb=[[dev newCommandQueue] commandBuffer];
    if(cb && [cb respondsToSelector:@selector(presentDrawable:afterMinimumDuration:)]){ Class cbc=object_getClass(cb);
      Method m=class_getInstanceMethod(cbc,@selector(presentDrawable:));
      if(m){ o_presentP=(void(*)(id,SEL,id))method_getImplementation(m); method_setImplementation(m,(IMP)my_presentP); LG("pacing: hook presentDrawable sur %s",class_getName(cbc)); } }
    else LG("pacing: presentDrawable:afterMinimumDuration: indisponible"); }
  if(gSS){ Class cml=objc_getClass("CAMetalLayer");
    if(cml){ Method m=class_getInstanceMethod(cml,@selector(setDrawableSize:));
      if(m){ o_setDS=(void(*)(id,SEL,CGSize))method_getImplementation(m); method_setImplementation(m,(IMP)my_setDS); LG("ss: hook drawableSize (x%.2f)",gSSFactor); } } }
  if(gMetalTrace) TS3MetalTraceEnable();
  if(gUpTrace) TS3UpTraceInit();
  if(gBiasTrace||gBiasFix||gStencilFix) TS3DepthBiasInit();
  { extern int gRedFix; if(gDrawSkip||gSnowFix||gWinFix||gFrostGuard||gPaintFix||gRedFix) TS3DrawSkipInit(); }
  { extern void TS3ToonInit(void); TS3ToonInit(); }
  { extern int gBufDiag; extern void TS3BufDiagInit(void); if(gBufDiag) TS3BufDiagInit(); }
  if(gLoadFix||gAudioDiag||gAudioFix||gClearFix||gAudioLP||gDepthClamp) TS3LabInit();
}
