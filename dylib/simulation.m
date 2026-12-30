// Simulation : mémoire des scripts. Sans réglage dans ts3fixes.conf => inactif.
//   simgc=1         supprime le nettoyage inutile fait à chaque tour et profite des attentes déjà longues
//   scriptheap=<Mo> taille de départ du tas des scripts (défaut du jeu : 40 Mo ; limitée à 1/8 de la mémoire du Mac)
//   simfast=1       scripts plus rapides : table des types bien rangée, setjmp sans appel système
//   simstats=1      relevé toutes les 60 s dans ~/Library/Logs/TS3-simulation.log
//
// Boucle du simulateur (FUN_10071dba0, jeu Mac 1.70) : 30 tours par seconde au plus. À chaque tour, elle avance le
// nettoyage du tas pendant 0,5 à 1,5 ms (FUN_1005cab00). Or le suivi des pages modifiées n'existe pas sur Mac :
// FUN_100683e60 les marque toutes, donc la phase finale doit tout relire et ce nettoyage ne finit pas (mesuré : le
// compteur de cycles n'avance qu'avec les nettoyages complets). Le jeu fait un nettoyage complet, bloquant, quand le
// tas est plein (FUN_100712550) : c'est lui qui libère la mémoire, et il reste en place.
//   1. Le nettoyage de chaque tour est sauté.
//   2. Un tas plus grand espace les nettoyages complets.
//   3. Après un tour de plus de 2 s (chargement, sauvegarde), le nettoyage complet est fait tout de suite s'il y a
//      assez à libérer, au lieu de tomber pendant le jeu.
//
// Scripts (moteur Mono interprété). Relevé des piles pendant les tours de plus de 50 ms :
//   a. Environ 30 % du temps dans la recherche d'un objet Type (FUN_100674580). Sa table range les types d'après leur nom
//      seul (FUN_100674830), et 4 955 types du jeu s'appellent « Definition » : même case, comparés un par un. On range
//      d'après l'adresse de la classe, que la comparaison du jeu (FUN_100674950) exige déjà identique.
//   b. Environ 12 % dans setjmp : sur Mac, il lit le masque des signaux par un appel système à chaque fois. _setjmp et
//      _longjmp font la même chose sans ce masque, que le jeu n'utilise pas ici.
#import <Foundation/Foundation.h>
#include <setjmp.h>
#include <dlfcn.h>
#include "fishhook.h"
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <stdatomic.h>
#include <time.h>
#include <unistd.h>

static intptr_t S;
#define A(x) ((uintptr_t)(x##ULL) + (uintptr_t)S)
#define U64(x) (*(volatile unsigned long long *)A(x))

typedef int (*gc_f)(void *);
typedef void (*full_f)(void);
typedef void (*one_f)(void *);
typedef void (*cmd_f)(void *, unsigned);
typedef void (*world_f)(float, float, void *);
static gc_f oGC; static full_f oFull; static one_f oLimit, oScripts, oStart; static cmd_f oCmd; static world_f oWorld;
static int gSkip, gStats, gWant; static char gLogPath[1024];

static double nowMs(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static unsigned long long allocMB(void) { return U64(0x101790318) >> 17; }   // mots de 8 octets alloués depuis le dernier nettoyage

// ---------- relevé (fil du simulateur, sauf gFull*) ----------
enum { SCRIPTS, WORLD, CMDS, GC, OTHER, NPH };
static const char *const kPh[NPH] = { "scripts", "monde", "commandes", "nettoyage", "autre" };
static double tWin, tTurn, ph[NPH], busySum, idleSum, busyMax, gcSum; static unsigned nTurn, nGC, nSlow, slowBy[NPH], hist[201];
static double slowMax[NPH];
static _Atomic unsigned gFullN, gFullWait; static _Atomic unsigned long long gFullUs, gFullMaxUs;

static void flushWindow(double t) {
  unsigned acc = 0, p50 = 0, p99 = 0;
  for (int i = 0; i <= 200; i++) { acc += hist[i]; if (!p50 && acc * 2 >= nTurn) p50 = i + 1; if (!p99 && acc * 100ull >= nTurn * 99ull) p99 = i + 1; }
  unsigned fn = atomic_exchange(&gFullN, 0), fw = atomic_exchange(&gFullWait, 0);
  double fs = atomic_exchange(&gFullUs, 0) / 1e3, fm = atomic_exchange(&gFullMaxUs, 0) / 1e3;
  FILE *f = fopen(gLogPath, "a");
  if (f) {
    time_t c = time(NULL); struct tm m; localtime_r(&c, &m);
    fprintf(f, "%02d:%02d:%02d durée=%.0fs tours=%u (%.1f/s) calcul médian<=%ums p99<=%ums max=%.0fms repos=%.0f%% | nettoyage par tour=%u %.0fms | complets=%u %.0fms max=%.0fms (dont %u pendant une attente)"
               " | tas=%llu Mo alloué=%llu Mo cycles=%llu | tours>80ms=%u :",
            m.tm_hour, m.tm_min, m.tm_sec, (t - tWin) / 1e3, nTurn, nTurn * 1e3 / (t - tWin), p50, p99, busyMax, idleSum * 100 / (t - tWin),
            nGC, gcSum, fn, fs, fm, fw, U64(0x1017902d0) >> 20, allocMB(), U64(0x10177e0b8), nSlow);
    for (int i = 0; i < NPH; i++) if (slowBy[i]) fprintf(f, " %s=%u(max %.0fms)", kPh[i], slowBy[i], slowMax[i]);
    fputc('\n', f); fclose(f);
  }
  tWin = t; busyMax = idleSum = gcSum = 0; nTurn = nGC = nSlow = 0; memset(hist, 0, sizeof hist); memset(slowBy, 0, sizeof slowBy); memset(slowMax, 0, sizeof slowMax);
}

static void hFull(void) {
  double t = nowMs(); oFull(); unsigned long long us = (unsigned long long)((nowMs() - t) * 1e3);
  atomic_fetch_add(&gFullN, 1); atomic_fetch_add(&gFullUs, us); if (us > atomic_load(&gFullMaxUs)) atomic_store(&gFullMaxUs, us);
}
static int hGC(void *stop) {   // même endroit que l'appel d'origine : aucun script en cours
  double t = nowMs(); int r = 0;
  if (!gSkip) r = oGC(stop);
  else if (gWant) { gWant = 0; atomic_fetch_add(&gFullWait, 1); hFull(); r = 1; }
  t = nowMs() - t; ph[GC] += t; gcSum += t; nGC += !gSkip;
  return r;
}
static void hScripts(void *a) { double t = nowMs(); oScripts(a); ph[SCRIPTS] += nowMs() - t; }
static void hStart(void *a) { double t = nowMs(); oStart(a); ph[SCRIPTS] += nowMs() - t; }
static void hCmd(void *a, unsigned n) { double t = nowMs(); oCmd(a, n); ph[CMDS] += nowMs() - t; }
static void hWorld(float x, float y, void *a) { double t = nowMs(); oWorld(x, y, a); ph[WORLD] += nowMs() - t; }

#ifdef SIM_PROF
#include "simprof.h"   // outil d'analyse (fix/tools/simulation), absent de l'app
#else
#define PROF_BUSY(x) ((void)0)
#endif

static void hLimit(void *a) {   // fin de tour : pause du limiteur du jeu, inchangée
  double t = nowMs(); PROF_BUSY(0);
  if (tTurn) {
    double b = t - tTurn;
    // Au moins 1/4 du tas alloué depuis le dernier nettoyage, et une attente déjà longue.
    if (gSkip && b > 2000 && allocMB() * 4 > (U64(0x1017902d0) >> 20)) gWant = 1;
    if (gStats) {
      nTurn++; hist[b < 200 ? (int)b : 200]++; if (b > busyMax) busyMax = b;
      if (b > 80) {
        ph[OTHER] = b - ph[SCRIPTS] - ph[WORLD] - ph[CMDS] - ph[GC]; int k = 0;
        for (int i = 1; i < NPH; i++) if (ph[i] > ph[k]) k = i;
        nSlow++; slowBy[k]++; if (b > slowMax[k]) slowMax[k] = b;
      }
    }
  } else tWin = t;
  oLimit(a);
  tTurn = nowMs(); idleSum += tTurn - t; memset(ph, 0, sizeof ph); PROF_BUSY(1);
  if (gStats && tTurn - tWin >= 60000) flushWindow(tTurn);
}

// ---------- scripts plus rapides ----------
typedef unsigned (*hash_f)(void *);
static hash_f oHash; static int gFast;
struct mtype { void *data; uint32_t bits; };   // MonoType : bits 16-23 genre, bit 30 par référence
static unsigned hHash(void *a) {
  const struct mtype *t = a; unsigned k = t->bits >> 16 & 0xff;
  if (k != 0x11 && k != 0x12 && k != 0x1d) return oHash(a);   // seuls structure, classe et tableau simple se comparent par adresse
  uint64_t x = (uint64_t)(uintptr_t)t->data >> 3; x *= 0x9e3779b97f4a7c15ull;
  return (unsigned)(x >> 32) ^ ((t->bits >> 24 & 0x40) | k) * 31u;
}

// ---------- installation ----------
static void note(const char *m) {
  if (!gStats) return;
  FILE *f = fopen(gLogPath, "a"); if (f) { fprintf(f, "=== pid %d : %s\n", getpid(), m); fclose(f); }
}
static int same(uintptr_t a, const char *hex) {
  size_t n = strlen(hex) / 2; const unsigned char *p = (const unsigned char *)a;
  for (size_t i = 0; i < n; i++) { unsigned v; sscanf(hex + 2 * i, "%2x", &v); if (p[i] != v) return 0; }
  return 1;
}
static int redirect(uintptr_t site, uintptr_t expect, uintptr_t to) {
  int32_t d; memcpy(&d, (void *)(site + 1), 4);
  if (*(unsigned char *)site != 0xe8 || site + 5 + d != expect) return 0;
  intptr_t nd = (intptr_t)to - (intptr_t)(site + 5); if (nd != (int32_t)nd) return 0;
  long pg = sysconf(_SC_PAGESIZE); uintptr_t b = (site + 1) & ~(uintptr_t)(pg - 1);
  size_t len = (site + 5 - b > (uintptr_t)pg) ? 2 * pg : pg;
  if (mprotect((void *)b, len, PROT_READ | PROT_WRITE | PROT_EXEC)) return 0;
  int32_t v = (int32_t)nd; memcpy((void *)(site + 1), &v, 4);
  mprotect((void *)b, len, PROT_READ | PROT_EXEC);
  return 1;
}
static uintptr_t relays(uintptr_t top) {   // une page à moins de 2 Go du code du jeu
  vm_address_t at = (top + 0xfffff) & ~(vm_address_t)0xfffff;
  for (int k = 0; k < 512; k++, at += 0x100000) if (vm_allocate(mach_task_self(), &at, 16384, VM_FLAGS_FIXED) == KERN_SUCCESS) return at;
  return 0;
}
static void jump(uintptr_t at, void *to) {   // movabs rax, cible ; jmp rax
  unsigned char *s = (unsigned char *)at; s[0] = 0x48; s[1] = 0xb8; memcpy(s + 2, &to, 8); s[10] = 0xff; s[11] = 0xe0;
}
static int installFast(uintptr_t top, const struct mach_header *mh) {
  uintptr_t lea = A(0x10067461b);
  if (!same(lea, "488d3d0e020000488d3527030000ba02") || !same(A(0x100674830), "554889e5415741565350448b7f084489") ||
      !same(A(0x100674580), "554889e5415741564155415453504989")) { note("scripts : code du jeu inattendu, rien d'installé"); return 0; }
  uintptr_t at = relays(top); if (!at) { note("scripts : pas de place pour le relais"); return 0; }
  oHash = (hash_f)A(0x100674830); jump(at, (void *)hHash);
  if (mprotect((void *)at, 16384, PROT_READ | PROT_EXEC)) { note("scripts : relais refusé"); return 0; }
  intptr_t nd = (intptr_t)at - (intptr_t)(lea + 7); if (nd != (int32_t)nd) return 0;   // lea rdi, [fonction de rangement]
  long pg = sysconf(_SC_PAGESIZE); uintptr_t b = lea & ~(uintptr_t)(pg - 1); size_t len = (lea + 7 - b > (uintptr_t)pg) ? 2 * pg : pg;
  if (mprotect((void *)b, len, PROT_READ | PROT_WRITE | PROT_EXEC)) { note("scripts : page protégée"); return 0; }
  int32_t v = (int32_t)nd; memcpy((void *)(lea + 3), &v, 4); mprotect((void *)b, len, PROT_READ | PROT_EXEC);
  if (mh) {   // les deux ensemble, et seulement dans l'exécutable du jeu
    void *sj = dlsym(RTLD_DEFAULT, "_setjmp"), *lj = dlsym(RTLD_DEFAULT, "_longjmp");
    struct rebinding rb[] = { { "setjmp", sj, NULL }, { "longjmp", lj, NULL } };
    if (sj && lj) rebind_symbols_image((void *)mh, S, rb, 2);
  }
  note("scripts plus rapides : installé"); return 1;
}
static int install(uintptr_t top) {
  struct { uintptr_t a; const char *hex; } chk[] = {
    { A(0x10071dba0), "554889e54157415641554154534881ec" },   // boucle du simulateur
    { A(0x10071dd9c), "e85fcdeaff488d0d200306018b01488d" },   // nettoyage du tour
    { A(0x10071e3ba), "e8e1b658008b45c884c00f84a0fcffff" },   // limiteur, fin de tour
    { A(0x1005cb0fc), "e84f741400bb01000000e9e101000083" },   // nettoyage complet, tas plein
    { A(0x1005cab00), "554889e54157415653504889fb4c8d35" },
    { A(0x100ca9aa0), "554889e54156534883ec1080bfa00a00" },
    { A(0x100712550), "554889e55de9c68eebff660f1f440000" },
    { A(0x10071dd4d), "e81e0800004889dfe87648c3ff4c89e7" },   // scripts de début de tour
    { A(0x10071e570), "554889e54157415641554154534883ec" },
    { A(0x10071f1a0), "554889e54157415641554154534881ec" },
    { A(0x1008b9d40), "554889e54156534883ec10f30f114de8" },
    { A(0x10071bfd0), "554889e54157415641554154534881ec" },
  };
  for (unsigned i = 0; i < sizeof chk / sizeof *chk; i++) if (!same(chk[i].a, chk[i].hex)) { note("code du jeu inattendu, rien d'installé"); return 0; }
  uintptr_t at = relays(top); if (!at) { note("pas de place pour les relais, rien d'installé"); return 0; }
  oGC = (gc_f)A(0x1005cab00); oFull = (full_f)A(0x100712550); oLimit = (one_f)A(0x100ca9aa0);
  oScripts = (one_f)A(0x10071f1a0); oStart = (one_f)A(0x10071e570); oCmd = (cmd_f)A(0x10071bfd0); oWorld = (world_f)A(0x1008b9d40);
  struct { uintptr_t site, orig; void *to; int want; } r[] = {
    { A(0x10071dd9c), A(0x1005cab00), (void *)hGC, 1 },
    { A(0x10071e3ba), A(0x100ca9aa0), (void *)hLimit, 1 },
    { A(0x1005cb0fc), A(0x100712550), (void *)hFull, gStats },
    { A(0x10071dd4d), A(0x10071e570), (void *)hStart, gStats },
    { A(0x10071df8e), A(0x10071f1a0), (void *)hScripts, gStats }, { A(0x10071e263), A(0x10071f1a0), (void *)hScripts, gStats },
    { A(0x10071dd30), A(0x10071bfd0), (void *)hCmd, gStats },     { A(0x10071e235), A(0x10071bfd0), (void *)hCmd, gStats },
    { A(0x10071df43), A(0x1008b9d40), (void *)hWorld, gStats },   { A(0x10071dfbc), A(0x1008b9d40), (void *)hWorld, gStats },
    { A(0x10071e0b9), A(0x1008b9d40), (void *)hWorld, gStats },   { A(0x10071e1f3), A(0x1008b9d40), (void *)hWorld, gStats },
  };
  const int n = sizeof r / sizeof *r;
  for (int i = 0; i < n; i++) jump(at + 16 * i, r[i].to);
  if (mprotect((void *)at, 16384, PROT_READ | PROT_EXEC)) { note("relais refusés, rien d'installé"); return 0; }
  for (int i = 0; i < n; i++) if (r[i].want && !redirect(r[i].site, r[i].orig, at + 16 * i)) {
    while (--i >= 0) if (r[i].want) redirect(r[i].site, at + 16 * i, r[i].orig);
    note("redirection impossible, rien d'installé"); return 0;
  }
  note("installé"); return 1;
}

#ifndef SIM_TEST
__attribute__((constructor)) static void init(void) {
  const char *home = getenv("HOME"), *prog = getprogname(); if (!home || !prog || strcmp(prog, "The Sims 3")) return;
  char path[1024], line[256]; int heap = 0;
  snprintf(path, sizeof path, "%s/Library/Application Support/TS3MacFixes/ts3fixes.conf", home);
  FILE *cfg = fopen(path, "r"); if (!cfg) return;
  while (fgets(line, sizeof line, cfg)) {
    int v;
    if (sscanf(line, "simgc=%d", &v) == 1) gSkip = v == 1;
    if (sscanf(line, "simfast=%d", &v) == 1) gFast = v == 1;
    if (sscanf(line, "simstats=%d", &v) == 1) gStats = v == 1;
    if (sscanf(line, "scriptheap=%d", &v) == 1 && v >= 64 && v <= 2000) heap = v;
  }
  fclose(cfg);
  if (!gSkip && !gFast && !gStats && !heap) return;
  const struct mach_header_64 *mh = (const void *)_dyld_get_image_header(0);
  static const unsigned char want[16] = { 0xdd,0x1c,0x18,0x79,0x51,0x57,0x36,0xf5,0x91,0x88,0x17,0xd5,0xe0,0x3f,0xdd,0x95 };
  const struct load_command *lc = (const void *)(mh + 1); int ok = 0; uintptr_t top = 0;
  for (unsigned i = 0; i < mh->ncmds; i++) {
    if (lc->cmd == LC_UUID) ok = memcmp(((const struct uuid_command *)lc)->uuid, want, 16) == 0;
    if (lc->cmd == LC_SEGMENT_64) { const struct segment_command_64 *g = (const void *)lc; if (g->vmaddr + g->vmsize > top) top = g->vmaddr + g->vmsize; }
    lc = (const void *)((const char *)lc + lc->cmdsize);
  }
  if (!ok) return;
  snprintf(gLogPath, sizeof gLogPath, "%s/Library/Logs/TS3-simulation.log", home);
  uint64_t ram = 0; size_t rs = sizeof ram; sysctlbyname("hw.memsize", &ram, &rs, NULL, 0);
  if (heap && ram && heap > (int)(ram >> 23)) heap = (int)(ram >> 23);
  if (heap) {   // lue par le jeu à l'initialisation des scripts, donc après ce constructeur
    char v[32]; snprintf(v, sizeof v, "%d", heap << 20); setenv("GC_INITIAL_HEAP_SIZE", v, 0);
  }
  char m[96]; snprintf(m, sizeof m, "simgc=%d simfast=%d scriptheap=%d", gSkip, gFast, heap); note(m);
  S = _dyld_get_image_vmaddr_slide(0);
  if (gFast) installFast(top + S, _dyld_get_image_header(0));
  if (gSkip || gStats) install(top + S);
}
#endif
