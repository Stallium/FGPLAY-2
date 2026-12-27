#include <dlfcn.h>
#include <stdio.h>
int main(int argc,char**argv){if(argc!=3)return 2;void*h=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!h){fprintf(stderr,"%s\n",dlerror());return 3;}int(*run)(const char*)=dlsym(h,"probe_run");if(!run)return 4;int result=run(argv[2]);if(dlclose(h))return 5;return result;}
