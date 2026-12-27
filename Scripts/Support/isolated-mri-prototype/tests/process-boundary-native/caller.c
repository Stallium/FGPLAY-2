/* Ordinary-header caller TU plus exact Darwin popen spellings. */
#include <stdio.h>
#include <unistd.h>
#include <stdint.h>
extern FILE *base_popen(const char*,const char*) __asm__("_popen");
extern FILE *extended_popen(const char*,const char*) __asm__("_popen$DARWIN_EXTSN");
__attribute__((visibility("default"))) int64_t process_probe(int which,const char *path,const char *command,FILE *stream) {
 char *args[]={(char*)"rpgmr-owned-fixture",(char*)"arg",NULL};char *env[]={(char*)"RPGMR_OWNED_FIXTURE=1",NULL};
 switch(which) {
  case 0:return fork();
  case 1:return execl(path,"rpgmr-owned-fixture","arg",(char*)NULL);
  case 2:return execle(path,"rpgmr-owned-fixture","arg",(char*)NULL,env);
  case 3:return execv(path,args);
  case 4:return execve(path,args,env);
  case 5:return (intptr_t)popen(command,"r");
  case 6:return (intptr_t)base_popen(command,"r");
  case 7:return (intptr_t)extended_popen(command,"r");
  case 8:return pclose(stream);
  default:return -999;
 }
}
