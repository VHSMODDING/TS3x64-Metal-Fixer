// Son des instruments pendant les jam sessions et les concerts de groupe. Option jamfix=1 dans ts3fixes.conf (absente => inactif).
//
// Le jeu Mac 1.70 joue tous les instruments d'une jam avec un seul lecteur groupé (SoundArray). FUN_100a8dd70 écrit pour
// chaque instrument : objet (8 octets), nom du son, position, terrain, pièce (4), étage (4). Le terrain est une adresse :
// 4 octets dans le jeu 32 bits, 8 ici. FUN_100e80f70 relit toujours trois nombres de 4 octets : le premier instrument reçoit
// un mauvais terrain, une mauvaise pièce et un mauvais étage, et les suivants sont décalés de 4 octets, donc illisibles.
// On relit quatre nombres. La place existe déjà sur la pile (rbp-0x27c, 4 octets que la fonction n'utilise pas).
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

static const struct { uint64_t at; unsigned char n, old[8], new[8]; } kJam[] = {
  { 0x100e8136a, 5, { 0xba,0x03,0,0,0 },                          { 0xba,0x04,0,0,0 } },                            // 3 nombres -> 4
  { 0x100e8153b, 7, { 0x48,0x63,0x95,0x78,0xfd,0xff,0xff },       { 0x48,0x8b,0x95,0x78,0xfd,0xff,0xff } },         // terrain sur 8 octets
  { 0x100e81563, 8, { 0xf3,0x0f,0x2a,0x85,0x7c,0xfd,0xff,0xff },  { 0xf3,0x0f,0x2a,0x85,0x80,0xfd,0xff,0xff } },    // pièce
  { 0x100e81588, 8, { 0xf3,0x0f,0x2a,0x85,0x80,0xfd,0xff,0xff },  { 0xf3,0x0f,0x2a,0x85,0x84,0xfd,0xff,0xff } },    // étage
};
enum { NJAM = sizeof kJam / sizeof *kJam };

int ts3_jam_patch(intptr_t slide) {   // tout ou rien
  for (int i = 0; i < NJAM; i++) if (memcmp((void *)(kJam[i].at + slide), kJam[i].old, kJam[i].n)) return 0;
  uintptr_t pg = (uintptr_t)sysconf(_SC_PAGESIZE), b = (kJam[0].at + slide) & ~(pg - 1);
  size_t len = ((kJam[NJAM - 1].at + slide + 8 - b) + pg - 1) & ~(pg - 1);
  if (mprotect((void *)b, len, PROT_READ | PROT_WRITE | PROT_EXEC)) return 0;
  for (int i = 0; i < NJAM; i++) memcpy((void *)(kJam[i].at + slide), kJam[i].new, kJam[i].n);
  mprotect((void *)b, len, PROT_READ | PROT_EXEC);
  return 1;
}

#ifndef JAM_TEST
__attribute__((constructor)) static void init(void) {
  const char *home = getenv("HOME"), *prog = getprogname(); if (!home || !prog || strcmp(prog, "The Sims 3")) return;
  char path[1024], line[256]; int on = 0;
  snprintf(path, sizeof path, "%s/Library/Application Support/TS3MacFixes/ts3fixes.conf", home);
  FILE *cfg = fopen(path, "r"); if (!cfg) return;
  while (fgets(line, sizeof line, cfg)) { int v; if (sscanf(line, "jamfix=%d", &v) == 1) on = v == 1; }
  fclose(cfg);
  if (!on) return;
  static const unsigned char want[16] = { 0xdd,0x1c,0x18,0x79,0x51,0x57,0x36,0xf5,0x91,0x88,0x17,0xd5,0xe0,0x3f,0xdd,0x95 };
  const struct mach_header_64 *mh = (const void *)_dyld_get_image_header(0);
  const struct load_command *lc = (const void *)(mh + 1); int ok = 0;
  for (unsigned i = 0; i < mh->ncmds; i++, lc = (const void *)((const char *)lc + lc->cmdsize))
    if (lc->cmd == LC_UUID) ok = memcmp(((const struct uuid_command *)lc)->uuid, want, 16) == 0;
  if (ok && !ts3_jam_patch(_dyld_get_image_vmaddr_slide(0))) fprintf(stderr, "[ts3fix] jam : code du jeu inattendu, rien d'installé\n");
}
#endif
