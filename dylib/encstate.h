// État suivi par encodeur de rendu, partagé par drawskip.m et toon.m.
// Remplace les objets associés (un verrou global + un NSNumber à chaque appel) par de simples champs.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdatomic.h>

@interface TS3EncState : NSObject { @public
    // drawskip.m
    uint64_t tag; uint32_t setMask; int kind;   // kind : 1 écran principal, 2 carré, 0 sans profondeur
    int curIdx;                                 // -1 = aucun
    BOOL skip, snowObj;
    float bias[3];
    id dssWin;
    __unsafe_unretained id snowPipe, weightPipe; // pipelines gardées en vie par l'encodeur
    __unsafe_unretained id bound[32];            // textures gardées en vie par le tampon de commandes
    uint32_t cFmt, cW, cH, zW, zH; BOOL hasC, hasZ; NSString *tgt;
    // toon.m
    uint64_t info; __unsafe_unretained id cb; id dummyCB;
    BOOL nonTonemap, hasVP, hasSc;
    id dss; MTLCullMode cull; MTLViewport vp; MTLScissorRect sc;
    unsigned long pass; int pipeCnt;
} @end

// Référence non comptée (l'encodeur garde l'état en vie) : évite un retain/release à chaque appel.
typedef __unsafe_unretained TS3EncState *TS3EncRef;
void *TS3EncFreshRaw(id enc);
void *TS3EncGetRaw(id enc);
#define TS3EncFresh(e) ((__bridge TS3EncRef)TS3EncFreshRaw(e))   // à appeler à la création de chaque encodeur
#define TS3EncGet(e)   ((__bridge TS3EncRef)TS3EncGetRaw(e))     // jamais nil si e ne l'est pas

// Petit cache pointeur de pipeline -> valeur, vidé dès qu'une pipeline est créée (adresse réutilisable).
extern _Atomic unsigned long gTS3PipeGen;
typedef struct { const void *p; unsigned long gen; uint64_t v; } TS3PipeSlot;
extern BOOL gTS3DrawHooks;   // drawskip.m installé : c'est lui qui crée l'état (son hook passe avant celui de toon.m)
