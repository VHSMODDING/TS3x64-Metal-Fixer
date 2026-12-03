// Experimental window dimension scaling; enabled only by explicit local config.
// Beta: supported executable only; disabled unless windowlight=1 in Fixer config.
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdatomic.h>
#include <sys/mman.h>
#include <unistd.h>
#include <dlfcn.h>
#include <math.h>
static intptr_t slide;
static unsigned char (*original)(void *,void *,void *,void *,unsigned char);
static _Atomic unsigned reports;

// Window light colour: keep its brightness, drop the sky-blue tint (slightly warm, like daylight).
// LITE light source record (128 bytes): type u32 @0, position @4, colour RGB floats @16, intensity @28.
static void neutralColour(unsigned char *r){
 float c[3];memcpy(c,r+16,12);
 if(!(isfinite(c[0])&&isfinite(c[1])&&isfinite(c[2])))return;
 float l=0.299f*c[0]+0.587f*c[1]+0.114f*c[2];if(l<=0)return;
 c[0]=l;c[1]=l*0.97f;c[2]=l*0.92f;memcpy(r+16,c,12);
}

static unsigned char probe(void *a,void *b,void *c,void *d,unsigned char e) {
 unsigned char ok=original(a,b,c,d,e);
 if(ok && b){
  // The loader obtains this interface through virtual slot 0x20.
  void *(*query)(void *,unsigned)=*(void *(**)(void *,unsigned))(*(char **)b+0x20);
  unsigned char *obj=query(b,0x03b48113);
  if(obj && *(uintptr_t *)obj==(uintptr_t)(0x10168e150ULL+slide)){
   unsigned count=*(unsigned *)(obj+0x4c);
   unsigned char *records=*(unsigned char **)(obj+0x50);
   if(records && count<=255){
    for(unsigned i=0;i<count;i++){
     unsigned char *r=records+i*128;unsigned type;float w,h;
     memcpy(&type,r,4);memcpy(&w,r+56,4);memcpy(&h,r+60,4);
     if(type==7||type==8)neutralColour(r);
     if(type==7 && isfinite(w)&&isfinite(h)&&w>0&&h>0){float factor=1.8f+0.8f*fminf(1.0f,sqrtf(w*h)/1.5f);w*=factor;h*=factor;memcpy(r+56,&w,4);memcpy(r+60,&h,4);}
     if(type==8 && isfinite(w)&&w>0){w*=1.8f+0.8f*fminf(1.0f,w/0.75f);memcpy(r+56,&w,4);}
    }
    if(atomic_fetch_add(&reports,1)>=100)return ok;
    FILE *f=fopen("/tmp/ts3-windowlight.log","a");
    if(f){for(unsigned i=0;i<count;i++){
     unsigned char *r=records+i*128;unsigned type;float intensity,width,height,col[3];
     memcpy(&type,r,4);memcpy(&intensity,r+28,4);memcpy(col,r+16,12);
     memcpy(&width,r+56,4);memcpy(&height,r+60,4);
     fprintf(f,"resource=%p source=%u type=%u colour=%g,%g,%g intensity=%g width_or_radius=%g height=%g\n",obj,i,type,col[0],col[1],col[2],intensity,width,height);
    }fclose(f);}
   }
  }
 }
 return ok;
}
__attribute__((constructor)) static void init(void){
 const char *home=getenv("HOME");if(!home)return;
 char path[2048],line[256];snprintf(path,sizeof(path),"%s/Library/Application Support/TS3MacFixes/ts3fixes.conf",home);
 FILE *cfg=fopen(path,"r");if(!cfg)return;int enabled=0;
 while(fgets(line,sizeof(line),cfg)){int v;if(sscanf(line,"windowlight=%d",&v)==1)enabled=v==1;}fclose(cfg);if(!enabled)return;

 const struct mach_header_64 *header=(const void *)_dyld_get_image_header(0);
 const unsigned char expected[16]={0xdd,0x1c,0x18,0x79,0x51,0x57,0x36,0xf5,0x91,0x88,0x17,0xd5,0xe0,0x3f,0xdd,0x95};
 const struct load_command *lc=(const void *)(header+1);int compatible=0;
 for(unsigned i=0;i<header->ncmds;i++){if(lc->cmd==LC_UUID)compatible=memcmp(((const struct uuid_command *)lc)->uuid,expected,16)==0;lc=(const void *)((const char *)lc+lc->cmdsize);}if(!compatible)return;
 slide=_dyld_get_image_vmaddr_slide(0);
 uintptr_t *slot=(uintptr_t *)(0x10168e228ULL+slide);
 FILE *f=fopen("/tmp/ts3-windowlight.log","a");
 // Factory virtual slot 0x70: the observed LITE parser, not generic loading.
 
 if(*slot!=0x100c14e30ULL+slide){if(f){fprintf(f,"Unsupported factory slot: %p\n",(void *)*slot);fclose(f);}return;}
 original=(void *)*slot;
 long page=sysconf(_SC_PAGESIZE);void *base=(void *)((uintptr_t)slot&~((uintptr_t)page-1));
 if(mprotect(base,page,PROT_READ|PROT_WRITE)){if(f){fprintf(f,"Cannot enable diagnostic\n");fclose(f);}return;}
 *slot=(uintptr_t)probe;
 if(f){fprintf(f,"Experimental window dimension scaling enabled\n");fclose(f);}
}
