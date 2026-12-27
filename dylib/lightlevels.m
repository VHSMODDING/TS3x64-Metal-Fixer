// Propagation de la lumière entre niveaux. Option lightlevels=1 dans ts3fixes.conf (absente => inactif), 2 = journal seul.
//
// Cause (moteur natif, adresses statiques) : FUN_100c12820(arbre du niveau, pièce) refait la liste des lampes
// d'une pièce avec les seules lampes de son niveau et de sa pièce (FUN_100c2b800 : node+0x28 == pièce+0x18).
// Une lampe ne traverse donc jamais un plancher absent (mezzanine, trémie, extérieur au-dessus des fondations).
//
// Correctif : après l'original, on ajoute à la pièce (LightingRoom::AddLight, FUN_1008ca130, sans inscrire la
// lampe dans la pièce) les lampes des niveaux juste au-dessus et au-dessous qui satisfont les mêmes conditions que
// le jeu et qui ont, à 2 cases au plus, une case sans plancher solide entre les deux niveaux où la pièce visée et la
// pièce de la lampe se touchent. Couleur, intensité, portée et extinction restent celles du moteur (lues à chaque
// image). Quand une pièce est refaite, les pièces du niveau voisin reliées par une ouverture sont marquées à refaire
// (ensemble mDirtyRooms de leur arbre), une seule fois, au tour suivant de la mise à jour de l'éclairage.
//
// Rien n'est modifié dans le fichier du jeu : en mémoire, trois appels (rel32) sont redirigés vers des relais.
// Tout est vérifié avant (UUID du jeu, octets des appels et des fonctions) ; au moindre écart, rien n'est installé.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <sys/mman.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <math.h>
#include <time.h>
#include <unistd.h>

static intptr_t S;
#define A(x) ((uintptr_t)(x##ULL) + (uintptr_t)S)
#define P(base, off, T) (*(T *)((char *)(base) + (off)))

typedef void (*rebuild_f)(char *tree, char *room);
typedef void (*addlight_f)(char *room, char *light);
typedef unsigned long (*solid_f)(char *lot, const signed char *ref, char a, char b, char c, void *d, char e);
typedef void (*insert_f)(void *out, void *set, int *key, long hash, long zero, int *key2);
typedef char *(*lotfind_f)(void *world, uintptr_t id, long zero);
typedef void (*tick_f)(char *mgr);
typedef void (*expo_f)(char *room);
typedef char *(*roomat_f)(float x, float z, char *ld);
typedef void (*getpos_f)(float *out, char *light);

static rebuild_f oRebuild; static addlight_f gAdd; static solid_f gSolid; static insert_f gInsert;
static lotfind_f gLotFind; static tick_f oTick; static expo_f oExpo;
static float gExpo = 0.5f, gBoost = 1.0f;   // adoucissement de la normalisation ; gBoost inutilisé (renfort dehors retiré)
static atomic_ulong nExpo; static roomat_f gRoomAt;
static float gThresh = 0.003f;
static int gMode;          // 1 = correctif ; 2 = journal seul (aucun ajout)
static atomic_int gToggleReq;   // Ctrl+Option+E : alterner avec / sans (appliqué au tour d'éclairage suivant)
static int gRadius = 2;    // cases autour de la lampe
static volatile int gOn = 1;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static atomic_ulong nCalls, nAdds, nProps, nSkipLot, nSuppressed;

// ---------- journal (borné) ----------
static FILE *gLog; static int gLines;
static void LG(const char *fmt, ...) {
  if (gLines > 4000) return;
  if (!gLog) gLog = fopen("/tmp/ts3-lightlevels.log", "a");
  if (!gLog) return;
  gLines++;
  va_list a; va_start(a, fmt); vfprintf(gLog, fmt, a); va_end(a); fputc('\n', gLog); fflush(gLog);
}

// ---------- mémoire du jeu ----------
static int readable(const void *p, size_t n) {
  char buf[64]; vm_size_t got = 0; if (n > sizeof buf) n = sizeof buf;
  if ((uintptr_t)p < 0x10000) return 0;
  return vm_read_overwrite(mach_task_self(), (vm_address_t)p, n, (vm_address_t)buf, &got) == KERN_SUCCESS && got == n;
}

// Table de hachage du jeu : seaux en base, nombre de seaux en base+8 ; noeud = {clé, valeur(+8), suivant(+0x10)}.
// La valeur est un vecteur {début, fin} de noeuds de lampes. Parcours identique au moteur.
typedef void (*visit_f)(char *item, void *ctx);
static void forEachItem(char *map, visit_f fn, void *ctx) {
  char **b = P(map, 0, char **); long cnt = P(map, 8, long);
  if (!b || cnt <= 0 || cnt > (1 << 20)) return;
  char *end = b[cnt]; char **bp = b; char *n = *bp;
  while (!n) { bp++; n = *bp; }
  int guard = 0;
  while (n != end && guard++ < 100000) {
    char **vec = P(n, 8, char **);
    if (vec) for (char **it = (char **)vec[0]; it && it != (char **)vec[1]; it++) fn(*it, ctx);
    n = P(n, 0x10, char *);
    while (!n) { bp++; n = *bp; }
  }
}

// Grille des cases d'un niveau (données de niveau LD) : +0x320 cases, +0x328 largeur, +0x32c profondeur.
static char *tileAt(char *ld, int x, int z) {
  int w = P(ld, 0x328, int), h = P(ld, 0x32c, int);
  if (x < 0 || z < 0 || x >= w || z >= h) return 0;
  char **g = P(ld, 0x320, char **);
  return g ? g[(unsigned)(z * w + x)] : 0;
}
static int inGrid(char *ld, int x, int z) { return x >= 0 && z >= 0 && x < P(ld, 0x328, int) && z < P(ld, 0x32c, int); }
static int member(char *t, int id) {   // FUN_100c1a430 : quatre quarts de case
  return P(t, 0x9c, int) == id || P(t, 0xb0, int) == id || P(t, 0xc4, int) == id || P(t, 0xd8, int) == id;
}
static int inRoom(char *ld, int x, int z, int id) {
  if (!inGrid(ld, x, z)) return 0;
  char *t = tileAt(ld, x, z);
  return t ? member(t, id) : id == 0;   // case absente : extérieur
}
// Monde -> grille (FUN_1009a15e0) : matrice inverse en LD+0x120, y remplacé par 0,5.
static void toGrid(char *ld, float x, float z, float *gx, float *gz) {
  float *m = (float *)(ld + 0x120);
  *gx = x * m[0] + 0.5f * m[4] + z * m[8] + m[12];
  *gz = x * m[2] + 0.5f * m[6] + z * m[10] + m[14];
}

// ---------- terrain (pour le test de plancher) ----------
static int lotValid(char *lot) {
  if (!readable(lot + 0x21c, 16) || !readable(lot + 0x340, 8)) return 0;
  char *fm = P(lot, 0x340, char *);
  if (!fm || !readable(fm + 8, 8) || P(fm, 8, char *) != lot) return 0;
  int w = P(lot, 0x21c, int), h = P(lot, 0x220, int), lo = P(lot, 0x224, int), hi = P(lot, 0x228, int);
  return w > 0 && w <= 256 && h > 0 && h <= 256 && lo >= -8 && lo <= 0 && hi >= 0 && hi <= 16;
}
static struct { char *ld; uintptr_t key; char *lot; } gLots[32]; static int gLotN;
static char *lotFor(char *ld) {
  uintptr_t key = P(ld, 0xd0, uintptr_t);
  for (int i = 0; i < gLotN; i++) if (gLots[i].ld == ld && gLots[i].key == key) return gLots[i].lot;
  char *lot = 0; const char *how = "aucun";
  void *world = *(void **)A(0x10178fa80);
  if (key && world) { char *c = gLotFind(world, key, 0); if (c && lotValid(c)) { lot = c; how = "par identifiant"; } }
  if (!lot && key && lotValid((char *)key)) { lot = (char *)key; how = "pointeur direct"; }
  int slot = gLotN < 32 ? gLotN++ : (int)(key % 32);
  gLots[slot].ld = ld; gLots[slot].key = key; gLots[slot].lot = lot;
  LG("terrain: niveau %p (niveau %d, grille %dx%d) clé %p -> %p (%s)%s", ld, P(ld, 0xc8, int), P(ld, 0x328, int),
     P(ld, 0x32c, int), (void *)key, lot, how,
     lot ? "" : " : test de plancher impossible, niveau ignoré");
  if (lot) LG("terrain: %p cases %dx%d niveaux %d..%d", lot, P(lot, 0x21c, int), P(lot, 0x220, int), P(lot, 0x224, int), P(lot, 0x228, int));
  return lot;
}
static int solidFloor(char *lot, int x, int z, int level) {
  if (x < 0 || z < 0 || x > 127 || z > 127 || level < -8 || level > 15) return 1;
  signed char ref[4] = { (signed char)x, (signed char)z, (signed char)level, 0x0f };
  return (gSolid(lot, ref, 1, 1, 0, 0, 1) & 0xff) != 0;    // World_HasSolidFloorImpl
}

// ---------- lampes ----------
static int lightOk(char *node) {   // mêmes conditions que FUN_100c2b800, sans l'égalité de pièce
  char *own = P(node, 0x30, char *), *li = P(node, 0x38, char *);
  if (!own || !li) return 0;
  unsigned char of = P(own, 0x110, unsigned char);
  if (!(of & 2) || !(P(li, 0x100, unsigned char) & 0x20)) return 0;
  float *c = (float *)(li + 0xe0);
  if (fabsf(c[0]) + fabsf(c[1]) + fabsf(c[2]) + fabsf(c[3]) < gThresh) return 0;
  int ty = P(li, 0xb0, int);
  return ty > 2 && (ty == 0xb || !(of & 4));
}
static int inList(char *room, char *li) {
  for (char **p = P(room, 0x128, char **), **e = P(room, 0x130, char **); p && p != e; p++) if (*p == li) return 1;
  return 0;
}

typedef struct {
  char *ld, *ld2, *lot, *room; int rid, upper, added, seen, logged, lo, hi, down;
} Ctx;

// Aucun plancher solide entre les deux niveaux sur cette case (tous les planchers intermédiaires ouverts).
static int openColumn(Ctx *c, int x, int z) {
  for (int lv = c->lo + 1; lv <= c->hi; lv++) if (solidFloor(c->lot, x, z, lv)) return 0;
  return 1;
}
// Côté lampe : la case ouverte est dans la pièce de la lampe, dans la pièce visée (vide d'une trémie rangé avec la
// pièce du dessous) ou dans aucune pièce.
static int lampSide(Ctx *c, int x, int z, int lroom) {
  if (!inGrid(c->ld2, x, z)) return 0;
  char *t = tileAt(c->ld2, x, z);
  if (!t) return 1;
  if (member(t, lroom) || member(t, c->rid)) return 1;
  return !P(t, 0x9c, int) && !P(t, 0xb0, int) && !P(t, 0xc4, int) && !P(t, 0xd8, int);
}
// Ouverture près de la lampe : vers le bas (lampe au-dessus) jusqu'à gRadius cases, vers le haut 1 case.
static int linked(Ctx *c, int lroom, float x, float z) {
  float gx, gz; toGrid(c->ld2, x, z, &gx, &gz);
  if (!isfinite(gx) || !isfinite(gz)) return 0;
  int r = c->down ? gRadius : (gRadius < 1 ? gRadius : 1);
  if (c->rid == 0 && lroom == 0) r = gRadius;          // extérieur : façade au-dessus des fondations
  int ix = (int)floorf(gx), iz = (int)floorf(gz); float lim = (r + 0.5f) * (r + 0.5f);
  for (int dz = -r; dz <= r; dz++) for (int dx = -r; dx <= r; dx++) {
    int tx = ix + dx, tz = iz + dz; float ex = tx + 0.5f - gx, ez = tz + 0.5f - gz;
    if (ex * ex + ez * ez > lim) continue;
    if (!inRoom(c->ld, tx, tz, c->rid) || !lampSide(c, tx, tz, lroom)) continue;
    if (!openColumn(c, tx, tz)) continue;
    return 1;
  }
  return 0;
}
static void visitLight(char *node, void *vc) {
  Ctx *c = vc; if (!node) return;
  c->seen++;
  if (!lightOk(node)) return;
  char *li = P(node, 0x38, char *);
  if (inList(c->room, li)) return;
  float x = P(li, 0x120, float), y = P(li, 0x124, float), z = P(li, 0x128, float);
  int lroom = P(node, 0x28, int);
  static int checks;
  if (checks < 8) {   // vérification croisée avec les fonctions du jeu
    checks++;
    float v[4] = { 0, 0, 0, 0 }; getpos_f gp = P(P(li, 0, char *), 0x50, getpos_f); gp(v, li);
    char *rr = gRoomAt(x, z, c->ld2); float gx, gz; toGrid(c->ld2, x, z, &gx, &gz);
    char *t = tileAt(c->ld2, (int)floorf(gx), (int)floorf(gz));
    LG("contrôle lampe %p : +0x120 = %.2f,%.2f,%.2f ; méthode = %.2f,%.2f,%.2f ; case %.2f,%.2f ; pièce du jeu %d, case %s, noeud %d",
       li, x, y, z, v[0], v[1], v[2], gx, gz, rr ? P(rr, 0x18, int) : -1, t ? (member(t, lroom) ? "oui" : "non") : "absente", lroom);
    float *m1 = (float *)(c->ld + 0x120), *m2 = (float *)(c->ld2 + 0x120);
    if (checks == 1) LG("contrôle grilles : niveau %d origine %.2f,%.2f / niveau %d origine %.2f,%.2f", P(c->ld, 0xc8, int), m1[12], m1[14],
                         P(c->ld2, 0xc8, int), m2[12], m2[14]);
  }
  if (!linked(c, lroom, x, z)) return;
  if (gMode == 1 && gOn) { gAdd(c->room, li); c->added++; atomic_fetch_add(&nAdds, 1); }
  if (atomic_load(&nAdds) < 300 && c->logged++ < 12)
    LG("  %s lampe %p type %d (pièce %d) %.2f,%.2f,%.2f -> pièce %d", gMode == 1 && gOn ? "ajout" : "candidate",
       li, P(li, 0xb0, int), lroom, x, y, z, c->rid);
}

// ---------- pièces à refaire au tour suivant ----------
// Fenêtre d'une seconde par pièce : une pièce marquée par nous (1) ou qui vient de propager (2) ne propage plus et
// n'est plus remise en file. Le jeu relance lui-même l'extérieur de tous les niveaux quand celui du rez-de-chaussée
// change : sans cette fenêtre, extérieur du rez-de-chaussée et des étages se relanceraient sans fin.
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
typedef struct { char *tree; int rid; int kind; double until; } Recent;
static Recent gRec[1024]; static int gRn;
static double gQuietUntil;   // après un essai A/B : tout est refait, pas de propagation
static int recentHas(char *tree, int rid, int kind, double t) {
  for (int i = 0; i < gRn; i++) if (gRec[i].tree == tree && gRec[i].rid == rid && gRec[i].kind == kind && gRec[i].until > t) return 1;
  return 0;
}
static void recentAdd(char *tree, int rid, int kind, double until) {
  double t = now();
  for (int i = 0; i < gRn; i++) if (gRec[i].tree == tree && gRec[i].rid == rid && gRec[i].kind == kind) { gRec[i].until = until; return; }
  for (int i = 0; i < gRn;) if (gRec[i].until <= t) gRec[i] = gRec[--gRn]; else i++;
  if (gRn < 1024) { gRec[gRn].tree = tree; gRec[gRn].rid = rid; gRec[gRn].kind = kind; gRec[gRn].until = until; gRn++; }
}
typedef struct { char *tree; int rid; } Pend;
static Pend gQueue[256]; static int gQn;
static void queueRoom(char *tree, int rid) {
  if (recentHas(tree, rid, 1, now())) return;
  for (int i = 0; i < gQn; i++) if (gQueue[i].tree == tree && gQueue[i].rid == rid) return;
  if (gQn < 256) { gQueue[gQn].tree = tree; gQueue[gQn].rid = rid; gQn++; atomic_fetch_add(&nProps, 1); }
}
static void propagate(Ctx *c, char *tree2) {
  int minx = P(c->room, 0x2c, int), minz = P(c->room, 0x34, int);
  unsigned sx = P(c->room, 0x120, unsigned), sz = P(c->room, 0x124, unsigned);
  int w = P(c->ld, 0x328, int), h = P(c->ld, 0x32c, int);
  if (sx > (unsigned)w) sx = w;
  if (sz > (unsigned)h) sz = h;
  int ids[16], n = 0;
  for (unsigned dz = 0; dz < sz; dz++) for (unsigned dx = 0; dx < sx; dx++) {
    int x = minx + (int)dx, z = minz + (int)dz;
    if (!inRoom(c->ld, x, z, c->rid) || !openColumn(c, x, z)) continue;
    char *t2 = tileAt(c->ld2, x, z);
    int q[4] = { 0, 0, 0, 0 }, k = 1;
    if (t2) { q[0] = P(t2, 0x9c, int); q[1] = P(t2, 0xb0, int); q[2] = P(t2, 0xc4, int); q[3] = P(t2, 0xd8, int); k = 4; }
    for (int j = 0; j < k; j++) {
      int f = 0; for (int i = 0; i < n; i++) if (ids[i] == q[j]) f = 1;
      if (!f && n < 16) ids[n++] = q[j];
    }
  }
  for (int i = 0; i < n; i++) queueRoom(tree2, ids[i]);
}

static void extra(char *T, char *R) {
  int L = P(T, 0x2e0, int);
  if (L < -4 || L > 7) return;
  char *C = P(T, 8, char *);
  if (!C || C + 0x10 + (long)(L + 4) * 0x2e8 != T) return;     // arbre d'un terrain seulement
  char *LD = P(T, 0, char *);
  if (!LD || P(R, 0, char *) != LD) return;
  int rid = P(R, 0x18, int);
  double t = now();
  int sup = t < gQuietUntil || recentHas(T, rid, 1, t) || recentHas(T, rid, 2, t);
  if (sup) atomic_fetch_add(&nSuppressed, 1);
  char *lot = lotFor(LD);
  if (!lot) { atomic_fetch_add(&nSkipLot, 1); return; }
  unsigned long call = atomic_load(&nCalls);
  static const int steps[4] = { 1, -1, 2, -2 };    // lampes au-dessus d'abord, puis double hauteur
  for (int si = 0; si < 4; si++) {
    int d = steps[si], L2 = L + d; if (L2 < -4 || L2 > 7) continue;
    char *T2 = C + 0x10 + (long)(L2 + 4) * 0x2e8;
    if (P(T2, 8, char *) != C || P(T2, 0x2e0, int) != L2) continue;
    char *LD2 = P(T2, 0, char *); if (!LD2) continue;
    Ctx c = { LD, LD2, lot, R, rid, L > L2 ? L : L2, 0, 0, 0, L < L2 ? L : L2, L > L2 ? L : L2, d > 0 };
    forEachItem(T2 + 0x110, visitLight, &c);
    if (!sup && gOn && gMode == 1) propagate(&c, T2);
    if (call <= 60 || c.added)
      if (atomic_load(&nAdds) < 300 || call <= 60)
        LG("pièce %d niveau %d (cases %d,%d +%ux%u, %ld lampes) <- niveau %d : %d lampes vues, %d ajoutées%s", rid, L,
           P(R, 0x2c, int), P(R, 0x34, int), P(R, 0x120, unsigned), P(R, 0x124, unsigned),
           (long)(P(R, 0x130, char **) - P(R, 0x128, char **)), L2, c.seen, c.added, sup ? " (rappel, sans propagation)" : "");
  }
  if (!sup) recentAdd(T, rid, 2, t + 1.0);
}

// Normalisation d'une pièce (FUN_1008cd1d0) : le moteur multiplie la lumière des lampes sur sols, terrain et murs
// (pièce+0x1e0) par 3/max quand sa lampe la plus forte dépasse 3. Une seule lampe forte assombrit tout l'extérieur
// d un terrain intérieur. On adoucit la baisse (scale^gExpo). Les pièces extérieures ne passent pas ici.
static void hExpo(char *room) {
  oExpo(room);
  if (!room || gMode != 1 || !gOn) return;
  float *sc = (float *)(room + 0x1e0), old = *sc;
  if (!isfinite(old) || old <= 0) return;
  float v = old < 1.0f ? powf(old, gExpo) : old;
  if (v > 4.0f) v = 4.0f;
  *sc = v;
  unsigned long n = atomic_fetch_add(&nExpo, 1);
  if (n < 40 || (old < 0.7f && n < 400))
    LG("luminosité pièce %d (%ld lampes) : %.3f -> %.3f", P(room, 0x18, int),
       (long)(P(room, 0x130, char **) - P(room, 0x128, char **)), old, v);
}

static void hRebuild(char *T, char *R) {
  oRebuild(T, R);
  unsigned long n = atomic_fetch_add(&nCalls, 1) + 1;
  if (n == 1) LG("premier passage : arbre %p pièce %p", T, R);
  if (!T || !R || !gMode) return;
  pthread_mutex_lock(&mu);
  extra(T, R);
  pthread_mutex_unlock(&mu);
}

// Toutes les pièces de tous les terrains chargés (essai A/B).
static void markAll(char *mgr) {
  char **b = P(mgr, 0x70, char **); long cnt = P(mgr, 0x78, long);
  if (!b || cnt <= 0 || cnt > (1 << 20)) return;
  char *end = b[cnt]; char **bp = b; char *n = *bp; int rooms = 0;
  while (!n) { bp++; n = *bp; }
  while (n != end) {
    char *C = P(n, 8, char *);
    if (C) for (int i = 0; i < 12; i++) {
      char *T = C + 0x10 + (long)i * 0x2e8, *LD = P(T, 0, char *);
      if (!LD) continue;
      char **rb = P(LD, 0x2d0, char **); unsigned long rc = P(LD, 0x2d8, unsigned long) & 0xffffffff;
      if (!rb || !rc || rc > (1 << 16)) continue;
      for (unsigned long k = 0; k < rc; k++)
        for (char *e = rb[k]; e && e != rb[rc]; e = P(e, 0x80, char *)) {
          int id = P(e, 0, int); char out[64];
          gInsert(out, T + 0x10, &id, id, 0, &id); rooms++;
        }
    }
    n = P(n, 0x10, char *);
    while (!n) { bp++; n = *bp; }
  }
  gQuietUntil = now() + 2.0;
  LG("%d pièces à refaire", rooms);
}
static int containerLoaded(char *mgr, char *tree) {
  char **b = P(mgr, 0x70, char **); long cnt = P(mgr, 0x78, long);
  if (!b || cnt <= 0 || cnt > (1 << 20)) return 0;
  char *end = b[cnt]; char **bp = b; char *n = *bp;
  while (!n) { bp++; n = *bp; }
  while (n != end) {
    char *C = P(n, 8, char *);
    if (C && tree >= C + 0x10 && tree < C + 0x10 + 12 * 0x2e8) return 1;
    n = P(n, 0x10, char *);
    while (!n) { bp++; n = *bp; }
  }
  return 0;
}

static void hTick(char *mgr) {
  oTick(mgr);   // mise à jour du jeu (traite les pièces à refaire)
  if (!mgr || !gMode) return;
  pthread_mutex_lock(&mu);
  // Pièces du niveau voisin : marquées à refaire, traitées par le jeu au prochain tour.
  double tq = now();
  for (int i = 0; i < gQn; i++) if (containerLoaded(mgr, gQueue[i].tree)) {
    int id = gQueue[i].rid; char out[64];
    gInsert(out, gQueue[i].tree + 0x10, &id, id, 0, &id);
    recentAdd(gQueue[i].tree, id, 1, tq + 1.0);
  }
  gQn = 0;
  // Ctrl+Option+E : alterner avec / sans, toutes les pièces refaites.
  static double t0, lastStat; double t = now();
  if (atomic_load(&nCalls) && !t0) { t0 = t; lastStat = t; }
  if (atomic_exchange(&gToggleReq, 0)) { gOn = !gOn; LG("Ctrl+Option+E : éclairage amélioré %s", gOn ? "ACTIF" : "coupé"); markAll(mgr); }
  if (t0 && t - lastStat > 30) {
    lastStat = t;
    LG("bilan : %lu pièces refaites, %lu ajouts, %lu propagations, %lu rappels, %lu sans terrain", atomic_load(&nCalls),
       atomic_load(&nAdds), atomic_load(&nProps), atomic_load(&nSuppressed), atomic_load(&nSkipLot));
  }
  pthread_mutex_unlock(&mu);
}


// ---------- halos ronds : lecture lissée des cartes de lumière dans les shaders ----------
// Le jeu compile ses shaders depuis leur source. Les cartes de lumière (LightMap, LightBasisMap0-3, terrainLightMap)
// sont calculées par case puis lues telles quelles : taches carrées. On remplace X.sample(samplerX, uv) par une
// lecture B-spline bicubique (4 lectures linéaires) : halos ronds et doux. Le fichier de shaders n'est pas modifié.
static int gSmooth = 2;   // 0 inchangé, 1 linéaire, 2 bicubique
static atomic_int nShaders;
static NSString *kSmoothFn =
  @"\ntemplate<typename T> static inline vec<T,4> ts3Smooth(texture2d<T, access::sample> t, sampler s, float2 uv) {\n"
   "  constexpr sampler ts3lin(filter::linear, address::clamp_to_edge);\n"
   "  float2 sz = float2(t.get_width(), t.get_height());\n"
   "  if (TS3MODE == 1 || sz.x < 2.0 || sz.y < 2.0) return t.sample(ts3lin, uv);\n"
   "  float2 p = uv * sz - 0.5; float2 i = floor(p); float2 f = p - i;\n"
   "  float2 f2 = f * f, f3 = f2 * f;\n"
   "  float2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0, w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;\n"
   "  float2 w2 = (1.0 + 3.0 * f + 3.0 * f2 - 3.0 * f3) / 6.0, w3 = f3 / 6.0;\n"
   "  float2 g0 = w0 + w1, g1 = w2 + w3;\n"
   "  float2 h0 = (i - 0.5 + w1 / g0) / sz, h1 = (i + 1.5 + w3 / g1) / sz;\n"
   "  float4 a = float4(t.sample(ts3lin, float2(h0.x, h0.y))), b = float4(t.sample(ts3lin, float2(h1.x, h0.y)));\n"
   "  float4 c = float4(t.sample(ts3lin, float2(h0.x, h1.y))), d = float4(t.sample(ts3lin, float2(h1.x, h1.y)));\n"
   "  return vec<T,4>(g0.y * (g0.x * a + g1.x * b) + g1.y * (g0.x * c + g1.x * d));\n"
   "}\n";
static NSString *smoothSource(NSString *src) {
  if (!gSmooth || !src) return src;
  if ([src rangeOfString:@"LightMap.sample("].location == NSNotFound && [src rangeOfString:@"LightBasisMap"].location == NSNotFound) return src;
  static NSRegularExpression *re; static dispatch_once_t once;
  dispatch_once(&once, ^{ re = [NSRegularExpression regularExpressionWithPattern:
    @"\\b(terrainLightMap|LightMap|LightBasisMap[0-3]|RoomLightMap)\\.sample\\(\\s*(sampler\\1)\\s*," options:0 error:nil]; });
  // Metal : 16 samplers au plus par fonction ; notre sampler linéaire en ajoute un.
  NSUInteger ns = [src componentsSeparatedByString:@"[[ sampler ("].count + [src componentsSeparatedByString:@"[[sampler("].count - 2;
  if (ns >= 16) return src;
  NSMutableString *m = [src mutableCopy];
  NSUInteger n = [re replaceMatchesInString:m options:0 range:NSMakeRange(0, m.length) withTemplate:@"ts3Smooth($1, $2,"];
  if (!n) return src;
  NSRange u = [m rangeOfString:@"using namespace metal;"];
  if (u.location == NSNotFound) return src;
  NSString *fn = [kSmoothFn stringByReplacingOccurrencesOfString:@"TS3MODE" withString:[NSString stringWithFormat:@"%d", gSmooth]];
  [m insertString:fn atIndex:NSMaxRange(u)];
  int k = atomic_fetch_add(&nShaders, 1) + 1;
  static atomic_int nTerrain; int tr = [src rangeOfString:@"terrainLightMap"].location != NSNotFound;
  int kt = tr ? atomic_fetch_add(&nTerrain, 1) + 1 : atomic_load(&nTerrain);
  if (k <= 3 || k % 25 == 0 || (tr && kt <= 3)) LG("halos : %d shaders lissés dont %d de terrain (%lu lectures dans le dernier)", k, kt, (unsigned long)n);
  return m;
}
typedef id (*libsrc_f)(id, SEL, NSString *, MTLCompileOptions *, NSError **);
typedef void (*libsrca_f)(id, SEL, NSString *, MTLCompileOptions *, MTLNewLibraryCompletionHandler);
static libsrc_f oLibSrc; static libsrca_f oLibSrcA;
static id hLibSrc(id self, SEL c, NSString *src, MTLCompileOptions *o, NSError **e) {
  NSString *s2 = smoothSource(src);
  id lib = oLibSrc(self, c, s2, o, e);
  if (!lib && s2 != src) { LG("halos : échec de compilation, source d'origine gardée"); lib = oLibSrc(self, c, src, o, e); }
  return lib;
}
static void hLibSrcA(id self, SEL c, NSString *src, MTLCompileOptions *o, MTLNewLibraryCompletionHandler h) {
  NSString *s2 = smoothSource(src);
  if (s2 == src) { oLibSrcA(self, c, src, o, h); return; }
  oLibSrcA(self, c, s2, o, ^(id<MTLLibrary> lib, NSError *err) {
    if (lib) { h(lib, err); return; }
    LG("halos : échec de compilation, source d'origine gardée"); oLibSrcA(self, c, src, o, h);
  });
}
static void installSmooth(void) {
  id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); if (!dev) return;
  Class dc = object_getClass(dev);
  Method m1 = class_getInstanceMethod(dc, @selector(newLibraryWithSource:options:error:));
  Method m2 = class_getInstanceMethod(dc, @selector(newLibraryWithSource:options:completionHandler:));
  if (m1) { oLibSrc = (libsrc_f)method_getImplementation(m1); method_setImplementation(m1, (IMP)hLibSrc); }
  if (m2) { oLibSrcA = (libsrca_f)method_getImplementation(m2); method_setImplementation(m2, (IMP)hLibSrcA); }
  LG("halos : lecture %s des cartes de lumière (%s)", gSmooth == 2 ? "bicubique" : "linéaire", class_getName(dc));
}

// ---------- installation ----------
static int same(uintptr_t a, const char *hex) {
  size_t n = strlen(hex) / 2; const unsigned char *p = (const unsigned char *)a;
  for (size_t i = 0; i < n; i++) { unsigned v; sscanf(hex + 2 * i, "%2x", &v); if (p[i] != v) return 0; }
  return 1;
}
static unsigned char *gStubs; static int gStubN;
static void *stub(void *target) {   // movabs rax, cible ; jmp rax
  unsigned char *s = gStubs + 16 * gStubN++;
  s[0] = 0x48; s[1] = 0xb8; memcpy(s + 2, &target, 8); s[10] = 0xff; s[11] = 0xe0;
  return s;
}
static int redirect(uintptr_t site, uintptr_t expect, void *to) {
  if (P(site, 0, unsigned char) != 0xe8) return 0;
  int32_t d = P(site, 1, int32_t);
  if (site + 5 + d != expect) return 0;
  intptr_t nd = (intptr_t)to - (intptr_t)(site + 5);
  if (nd != (int32_t)nd) return 0;
  long pg = sysconf(_SC_PAGESIZE); uintptr_t b = (site + 1) & ~(uintptr_t)(pg - 1);
  size_t len = ((site + 5 - b) > (uintptr_t)pg) ? 2 * pg : pg;
  if (mprotect((void *)b, len, PROT_READ | PROT_WRITE | PROT_EXEC)) return 0;
  int32_t v = (int32_t)nd; memcpy((void *)(site + 1), &v, 4);
  mprotect((void *)b, len, PROT_READ | PROT_EXEC);
  return 1;
}

__attribute__((constructor)) static void init(void) {
  const char *home = getenv("HOME"); if (!home) return;
  char path[2048], line[256]; snprintf(path, sizeof path, "%s/Library/Application Support/TS3MacFixes/ts3fixes.conf", home);
  FILE *cfg = fopen(path, "r"); if (!cfg) return;
  while (fgets(line, sizeof line, cfg)) {
    int v;
    if (sscanf(line, "lightlevels=%d", &v) == 1) gMode = v;
    if (sscanf(line, "lightlevels_radius=%d", &v) == 1 && v >= 0 && v <= 4) gRadius = v;
    float f;
    if (sscanf(line, "lightlevels_expo=%f", &f) == 1 && f >= 0 && f <= 1) gExpo = f;
    if (sscanf(line, "lightlevels_boost=%f", &f) == 1 && f >= 0.5f && f <= 2) gBoost = f;
    if (sscanf(line, "lightlevels_smooth=%d", &v) == 1 && v >= 0 && v <= 2) gSmooth = v;
  }
  fclose(cfg);
  if (gMode != 1 && gMode != 2) return;
  if (gMode == 1 && gSmooth) installSmooth();
  LG("=== lumière entre niveaux : mode %d (%s), rayon %d, pid %d ===", gMode, gMode == 1 ? "correctif" : "journal seul",
     gRadius, getpid());

  const struct mach_header_64 *mh = (const void *)_dyld_get_image_header(0);
  static const unsigned char want[16] = { 0xdd,0x1c,0x18,0x79,0x51,0x57,0x36,0xf5,0x91,0x88,0x17,0xd5,0xe0,0x3f,0xdd,0x95 };
  const struct load_command *lc = (const void *)(mh + 1); int ok = 0; uintptr_t top = 0;
  for (unsigned i = 0; i < mh->ncmds; i++) {
    if (lc->cmd == LC_UUID) ok = memcmp(((const struct uuid_command *)lc)->uuid, want, 16) == 0;
    if (lc->cmd == LC_SEGMENT_64) { const struct segment_command_64 *sg = (const void *)lc; if (sg->vmaddr + sg->vmsize > top) top = sg->vmaddr + sg->vmsize; }
    lc = (const void *)((const char *)lc + lc->cmdsize);
  }
  if (!ok) { LG("exécutable non reconnu (UUID) : rien d'installé"); return; }
  S = _dyld_get_image_vmaddr_slide(0);
  struct { uintptr_t a; const char *hex; } chk[] = {
    { A(0x100c12820), "554889e54157415641554154534883ec" },   // reconstruction des lampes d'une pièce
    { A(0x1008ca130), "554889e54157415641554154534883ec" },   // LightingRoom::AddLight
    { A(0x100f81f30), "554889e54157415653504889f34989fe" },   // plancher solide
    { A(0x100829da0), "554889e54157415641554154534883ec" },   // insertion dans un ensemble
    { A(0x10111e770), "554889e5415741564155415453504885" },   // terrain par identifiant
    { A(0x100aad400), "554889e5415741564155415453504989" },   // mise à jour de l'éclairage
    { A(0x100aae471), "e8aa4316004c8b7da04c897dd0488d7d" },   // appel 1 (pièce refaite à la demande)
    { A(0x100c12c2e), "e8edfbffff458b6718488b8398000000" },   // appel 2 (pièce refaite au tour)
    { A(0x100d241e3), "e81892d8ff803d819fa600007418488b" },   // appel de la mise à jour
    { A(0x1009a15e0), "554889e553500f2897300100000fc6c0" },   // pièce à une position (contrôle)
    { A(0x1008cd1d0), "554889e54157415641554154534881ec" },   // normalisation d'une pièce
    { A(0x1008ccb0d), "e8be0600000f2883900100000f294590" },   // son appel
  };
  for (unsigned i = 0; i < sizeof chk / sizeof *chk; i++)
    if (!same(chk[i].a, chk[i].hex)) { LG("octets inattendus en %p : rien d'installé", (void *)(chk[i].a - S)); return; }
  float th = *(float *)A(0x1014bc440); if (th > 0 && th < 1) gThresh = th;

  // Relais à moins de 2 Go des appels : juste après l'image du jeu.
  vm_address_t at = ((top + S) + 0xfffff) & ~(vm_address_t)0xfffff; kern_return_t kr = KERN_FAILURE;
  for (int k = 0; k < 512 && kr != KERN_SUCCESS; k++) { kr = vm_allocate(mach_task_self(), &at, 16384, VM_FLAGS_FIXED); if (kr) at += 0x100000; }
  if (kr != KERN_SUCCESS) { LG("pas de place pour les relais : rien d'installé"); return; }
  gStubs = (unsigned char *)at;
  oRebuild = (rebuild_f)A(0x100c12820); gAdd = (addlight_f)A(0x1008ca130); gSolid = (solid_f)A(0x100f81f30);
  gInsert = (insert_f)A(0x100829da0); gLotFind = (lotfind_f)A(0x10111e770); gRoomAt = (roomat_f)A(0x1009a15e0); oTick = (tick_f)A(0x100aad400); oExpo = (expo_f)A(0x1008cd1d0);
  void *sR = stub((void *)hRebuild), *sT = stub((void *)hTick), *sE = stub((void *)hExpo);
  if (mprotect(gStubs, 16384, PROT_READ | PROT_EXEC)) { LG("relais non exécutables : rien d'installé"); return; }
  int r1 = redirect(A(0x100aae471), A(0x100c12820), sR);
  int r2 = r1 && redirect(A(0x100c12c2e), A(0x100c12820), sR);
  int r3 = r2 && redirect(A(0x100d241e3), A(0x100aad400), sT);
  int r4 = r3 && redirect(A(0x1008ccb0d), A(0x1008cd1d0), sE);
  if (!(r1 && r2 && r3 && r4)) {   // remettre ce qui a été changé
    if (r3) redirect(A(0x100d241e3), (uintptr_t)sT, (void *)A(0x100aad400));
    if (r1) redirect(A(0x100aae471), (uintptr_t)sR, (void *)A(0x100c12820));
    if (r2) redirect(A(0x100c12c2e), (uintptr_t)sR, (void *)A(0x100c12820));
    LG("redirection impossible (%d %d %d %d) : rien d'installé", r1, r2, r3, r4); return;
  }
  if (gMode == 1) dispatch_async(dispatch_get_main_queue(), ^{
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *ev) {
      NSEventModifierFlags f = ev.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
      if (!((f & NSEventModifierFlagControl) && (f & NSEventModifierFlagOption)) || ev.keyCode != 14) return ev;   // touche E
      if (ev.isARepeat) return nil;
      atomic_store(&gToggleReq, 1);
      NSTask *x = [NSTask new]; x.launchPath = @"/usr/bin/say"; x.arguments = @[ gOn ? @"éclairage d'origine" : @"éclairage amélioré" ];
      @try { [x launch]; } @catch (...) {}
      return nil;
    }];
  });
  LG("installé : décalage %p, relais %p, seuil %.4f, normalisation ^%.2f", (void *)S, gStubs, gThresh, gExpo);
}
