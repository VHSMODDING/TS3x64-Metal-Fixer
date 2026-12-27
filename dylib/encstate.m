#import "encstate.h"
#import <objc/runtime.h>
@implementation TS3EncState @end
_Atomic unsigned long gTS3PipeGen = 1;
BOOL gTS3DrawHooks = NO;
static _Atomic unsigned long sGen = 1;   // change à chaque encodeur créé : une adresse réutilisée n'est jamais confondue
static char kState;
typedef struct { const void *enc; void *state; unsigned long gen; } Last;
static __thread Last tLast;              // dernier encodeur utilisé par ce thread
void *TS3EncFreshRaw(id enc) {
    if (!enc) return NULL;
    TS3EncState *s = [TS3EncState new]; s->curIdx = -1;
    objc_setAssociatedObject(enc, &kState, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // libéré avec l'encodeur
    unsigned long g = atomic_fetch_add(&sGen, 1) + 1;
    tLast = (Last){ (__bridge const void *)enc, (__bridge void *)s, g };
    return (__bridge void *)s;
}
void *TS3EncGetRaw(id enc) {
    Last *l = &tLast; unsigned long g = atomic_load_explicit(&sGen, memory_order_acquire);
    if (l->enc == (__bridge const void *)enc && l->gen == g) return l->state;
    if (!enc) return NULL;
    TS3EncState *s = objc_getAssociatedObject(enc, &kState);
    if (!s) return TS3EncFreshRaw(enc);
    *l = (Last){ (__bridge const void *)enc, (__bridge void *)s, g };
    return (__bridge void *)s;
}
