// Sortie audio du Mac à 96 000 Hz pendant la partie. Option soundcrackle=1 dans ts3fixes.conf (absente => inactif).
//
// Pendant que le jeu tourne, la sortie par défaut passe à 96 000 Hz si elle le permet ; la fréquence d'avant est notée
// dans TS3MacFixes/soundcrackle.restore et remise quand le jeu se ferme (ou au lancement suivant après un plantage).
// Rien d'autre : le tampon de sortie agrandi (2 048 trames) a été retiré le 2026-12-30, le son était mauvais avec.
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>

static char gRestorePath[2048];
static AudioObjectID gDev; static Float64 gOldRate; static int gChanged;

static Float64 devRate(AudioObjectID d) {
  AudioObjectPropertyAddress a = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
  Float64 r = 0; UInt32 sz = sizeof r;
  return AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &r) ? 0 : r;
}
static int setDevRate(AudioObjectID d, Float64 r) {
  AudioObjectPropertyAddress a = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
  return AudioObjectSetPropertyData(d, &a, 0, NULL, sizeof r, &r) == noErr;
}
static int devSupports(AudioObjectID d, Float64 r) {
  AudioObjectPropertyAddress a = { kAudioDevicePropertyAvailableNominalSampleRates, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
  UInt32 sz = 0; if (AudioObjectGetPropertyDataSize(d, &a, 0, NULL, &sz) || !sz || sz > 64 * sizeof(AudioValueRange)) return 0;
  AudioValueRange v[64]; if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, v)) return 0;
  for (UInt32 i = 0; i < sz / sizeof *v; i++) if (r >= v[i].mMinimum && r <= v[i].mMaximum) return 1;
  return 0;
}
static AudioObjectID devByUID(const char *uid) {
  CFStringRef s = CFStringCreateWithCString(NULL, uid, kCFStringEncodingUTF8); if (!s) return 0;
  AudioObjectID d = 0; AudioValueTranslation t = { &s, sizeof s, &d, sizeof d };
  AudioObjectPropertyAddress a = { kAudioHardwarePropertyDeviceForUID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
  UInt32 sz = sizeof t; OSStatus e = AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &sz, &t);
  CFRelease(s); return e ? 0 : d;
}
static int devUID(AudioObjectID d, char *out, size_t n) {
  AudioObjectPropertyAddress a = { kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
  CFStringRef s = NULL; UInt32 sz = sizeof s;
  if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &s) || !s) return 0;
  int ok = CFStringGetCString(s, out, (CFIndex)n, kCFStringEncodingUTF8); CFRelease(s); return ok;
}

// Fréquence notée par un lancement précédent qui n'a pas pu la remettre (plantage) : on la remet d'abord.
static void restoreLeftover(void) {
  FILE *f = fopen(gRestorePath, "r"); if (!f) return;
  char uid[512] = ""; double r = 0;
  if (fscanf(f, "%511s %lf", uid, &r) == 2 && r > 0) { AudioObjectID d = devByUID(uid); if (d) setDevRate(d, r); }
  fclose(f); unlink(gRestorePath);
}
static void restoreRate(void) {
  if (!gChanged) return;
  gChanged = 0;
  if (devRate(gDev) != gOldRate) setDevRate(gDev, gOldRate);
  unlink(gRestorePath);
}
static void onSignal(int sig) { restoreRate(); signal(sig, SIG_DFL); raise(sig); }

static void switchTo96k(void) {
  AudioObjectPropertyAddress a = { kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
  AudioObjectID d = 0; UInt32 sz = sizeof d;
  if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &sz, &d) || !d) return;
  Float64 old = devRate(d);
  if (old <= 0 || old == 96000 || !devSupports(d, 96000)) return;
  char uid[512]; if (!devUID(d, uid, sizeof uid)) return;
  FILE *f = fopen(gRestorePath, "w"); if (!f) return;
  fprintf(f, "%s %.0f\n", uid, old); fclose(f);
  if (!setDevRate(d, 96000)) { unlink(gRestorePath); return; }
  gDev = d; gOldRate = old; gChanged = 1;
  atexit(restoreRate);
  signal(SIGTERM, onSignal); signal(SIGINT, onSignal); signal(SIGHUP, onSignal);
}

__attribute__((constructor)) static void init(void) {
  const char *home = getenv("HOME"); if (!home) return;
  char path[2048], line[256]; snprintf(path, sizeof path, "%s/Library/Application Support/TS3MacFixes/ts3fixes.conf", home);
  snprintf(gRestorePath, sizeof gRestorePath, "%s/Library/Application Support/TS3MacFixes/soundcrackle.restore", home);
  FILE *cfg = fopen(path, "r"); int on = 0;
  if (cfg) { while (fgets(line, sizeof line, cfg)) { int v; if (sscanf(line, "soundcrackle=%d", &v) == 1) on = v == 1; } fclose(cfg); }
  restoreLeftover();            // même si l'option a été coupée entre-temps
  if (!on) return;
  // Seulement dans le jeu (la bibliothèque n'est chargée que par lui, mais on vérifie le nom du programme).
  const char *prog = getprogname(); if (!prog || strcmp(prog, "The Sims 3")) return;
  switchTo96k();
}
