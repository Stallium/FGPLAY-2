#include <dlfcn.h>
#include <errno.h>
#include <langinfo.h>
#include <locale.h>
#include <xlocale.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"FAIL line=%d errno=%d condition=%s\n",__LINE__,errno,#x);return 1;}}while(0)
struct API{void*image;int(*init)(const char*);int(*destroy)(void);char*(*info)(nl_item);};
static int load(struct API*a,const char*path){a->image=dlopen(path,RTLD_NOW|RTLD_LOCAL);if(!a->image){fprintf(stderr,"dlopen:%s\n",dlerror());return 0;}a->init=dlsym(a->image,"test_initialize");a->destroy=dlsym(a->image,"test_destroy");a->info=dlsym(a->image,"test_information");return a->init&&a->destroy&&a->info;}
struct Worker{struct API*a;const char*codeset;const char*datefmt;int failed;};
static void*worker(void*arg){struct Worker*w=arg;for(int i=0;i<5000;i++)if(strcmp(w->a->info(CODESET),w->codeset)||strcmp(w->a->info(D_T_FMT),w->datefmt)){w->failed=1;break;}return NULL;}
static int lifecycle(struct API*a,const char*utf8){errno=0;CHECK(!strcmp(a->info(CODESET),"")&&errno==ENXIO);errno=0;CHECK(a->init(NULL)==-1&&errno==EINVAL);errno=0;CHECK(a->init("")==-1&&errno==EINVAL);errno=0;CHECK(a->init("rpgmr-nonexistent-locale-20261003")==-1&&errno!=0);CHECK(a->init(utf8)==0);errno=0;CHECK(a->init("C")==-1&&errno==EALREADY);char cs[64],date[512];snprintf(cs,sizeof cs,"%s",a->info(CODESET));snprintf(date,sizeof date,"%s",a->info(D_T_FMT));struct Worker w={a,cs,date,0};pthread_t t;CHECK(!pthread_create(&t,NULL,worker,&w));CHECK(!pthread_join(t,NULL));CHECK(!w.failed);errno=EDOM;CHECK(a->destroy()==0&&errno==EDOM);errno=0;CHECK(!strcmp(a->info(CODESET),"")&&errno==ENXIO);errno=0;CHECK(a->destroy()==-1&&errno==ENXIO);errno=0;CHECK(a->init("C")==-1&&errno==EALREADY);return 0;}
static int isolation(struct API*a,struct API*b,const char*utf8){
 CHECK(setlocale(LC_ALL,"C"));char hostCS[64],hostDF[512];snprintf(hostCS,sizeof hostCS,"%s",nl_langinfo(CODESET));snprintf(hostDF,sizeof hostDF,"%s",nl_langinfo(D_T_FMT));
 locale_t oracle=newlocale(LC_ALL_MASK,utf8,NULL);CHECK(oracle);char utfCS[64],utfDF[512];snprintf(utfCS,sizeof utfCS,"%s",nl_langinfo_l(CODESET,oracle));snprintf(utfDF,sizeof utfDF,"%s",nl_langinfo_l(D_T_FMT,oracle));freelocale(oracle);
 CHECK(a->init("C")==0&&b->init(utf8)==0);CHECK(!strcmp(a->info(CODESET),hostCS));CHECK(!strcmp(b->info(CODESET),utfCS));CHECK(strcmp(a->info(CODESET),b->info(CODESET))!=0);CHECK(!strcmp(a->info(D_T_FMT),hostDF)&&!strcmp(b->info(D_T_FMT),utfDF));
 CHECK(!strcmp(nl_langinfo(CODESET),hostCS)&&!strcmp(nl_langinfo(D_T_FMT),hostDF));CHECK(!strcmp(setlocale(LC_ALL,NULL),"C"));
 const char *savedCS=a->info(CODESET),*savedDF=b->info(D_T_FMT);
 CHECK(setlocale(LC_ALL,utf8));CHECK(!strcmp(nl_langinfo(CODESET),utfCS));CHECK(!strcmp(a->info(CODESET),hostCS)&&!strcmp(b->info(CODESET),utfCS));CHECK(!strcmp(savedCS,hostCS)&&!strcmp(savedDF,utfDF));
 CHECK(setenv("LANG","C",1)==0);CHECK(unsetenv("LC_ALL")==0);CHECK(!strcmp(b->info(CODESET),utfCS));CHECK(setlocale(LC_ALL,""));CHECK(!strcmp(nl_langinfo(CODESET),hostCS));CHECK(!strcmp(b->info(D_T_FMT),utfDF));
 struct Worker wa={a,hostCS,hostDF,0},wb={b,utfCS,utfDF,0};pthread_t ta,tb;CHECK(!pthread_create(&ta,NULL,worker,&wa));CHECK(!pthread_create(&tb,NULL,worker,&wb));CHECK(!pthread_join(ta,NULL)&&!pthread_join(tb,NULL));CHECK(!wa.failed&&!wb.failed);
 CHECK(a->destroy()==0);CHECK(!strcmp(b->info(CODESET),utfCS));CHECK(!strcmp(nl_langinfo(CODESET),hostCS));CHECK(b->destroy()==0);CHECK(!strcmp(nl_langinfo(D_T_FMT),hostDF));return 0;
}
int main(int argc,char**argv){if(argc!=5)return 2;struct API a={0},b={0};CHECK(load(&a,argv[1])&&load(&b,argv[2]));CHECK(a.image!=b.image);int result;if(!strcmp(argv[3],"lifecycle"))result=lifecycle(&a,argv[4]);else if(!strcmp(argv[3],"isolation"))result=isolation(&a,&b,argv[4]);else return 3;CHECK(dlclose(a.image)==0&&dlclose(b.image)==0);if(!result)printf("LOCALE_CASE %s PASS locale=%s\n",argv[3],argv[4]);return result;}
