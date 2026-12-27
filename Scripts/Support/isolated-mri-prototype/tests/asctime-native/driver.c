#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"FAIL line=%d errno=%d condition=%s\n",__LINE__,errno,#x);return 1;}}while(0)
struct API {void *image;int(*init)(const char*);int(*destroy)(void);char*(*ascii)(const struct tm*);char*(*ascii_r)(const struct tm*,char*);char*(*ctime)(const time_t*);char*(*ctime_r)(const time_t*,char*);struct tm*(*local)(const time_t*);};
static void hex(const char*s){for(size_t i=0;s[i];i++)printf("%02x",(unsigned char)s[i]);}
static int compareASCII(struct API*a,const struct tm *value,int index) {
 struct tm unchanged=*value;unsigned char expected[90],actual[90];memset(expected,0xa5,sizeof expected);memset(actual,0xa5,sizeof actual);
 errno=0;char *e=asctime_r(value,(char*)expected+32);int ee=errno;
 errno=0;char *b=a->ascii_r(value,(char*)actual+32);int be=errno;
 if((!!e)!=(!!b)||memcmp(expected,actual,sizeof expected)||(e==NULL&&(ee!=be||be!=EOVERFLOW))) {
  fprintf(stderr,"ASCII_R_DIFF case=%d oracleSuccess=%d candidateSuccess=%d oracleErrno=%d candidateErrno=%d\n",index,e!=NULL,b!=NULL,ee,be);return 1;}
 for(size_t j=0;j<32;j++)CHECK(actual[j]==0xa5);
 for(size_t j=58;j<sizeof actual;j++)CHECK(actual[j]==0xa5);
 if(!b)for(size_t j=32;j<58;j++)CHECK(actual[j]==0xa5);
 errno=0;e=asctime(value);CHECK(e);char full[256];CHECK(strlen(e)<sizeof full);strcpy(full,e);
 errno=0;b=a->ascii(value);CHECK(b);if(strcmp(full,b)){fprintf(stderr,"ASCII_DIFF case=%d expected=%s actual=%s",index,full,b);return 1;}
 CHECK(!memcmp(value,&unchanged,sizeof unchanged));printf("ASCII case=%d r=%s errno=%d bytes=",index,actual[32]==0xa5?"overflow":"ok",be);hex(b);putchar('\n');return 0;
}
static int asciiCases(struct API*a) {
 struct tm values[32];int n=0;const time_t epochs[]={-1,0,1704198896};
 for(int i=0;i<3;i++)CHECK(gmtime_r(&epochs[i],&values[n++]));
 struct tm base=values[2];const int years[]={-1901,-1900,8099,8100,INT_MIN,INT_MAX,-11899};
 for(unsigned i=0;i<sizeof years/sizeof years[0];i++){values[n]=base;values[n++].tm_year=years[i];}
 for(int i=0;i<4;i++){values[n]=base;if(i<2)values[n].tm_mon=i==0?-1:12;else values[n].tm_wday=i==2?-1:7;n++;}
 for(int field=0;field<4;field++)for(int sign=0;sign<2;sign++) {values[n]=base;int v=sign?INT_MAX:INT_MIN;
  if(field==0)values[n].tm_mday=v;else if(field==1)values[n].tm_hour=v;else if(field==2)values[n].tm_min=v;else values[n].tm_sec=v;n++;}
 for(int sign=0;sign<2;sign++){values[n]=base;values[n].tm_mday=values[n].tm_hour=values[n].tm_min=values[n].tm_sec=sign?INT_MAX:INT_MIN;n++;}
 for(int i=0;i<n;i++)CHECK(!compareASCII(a,&values[i],i));printf("ASCII_CASE_COUNT %d\n",n);return 0;
}
static int ctimeCases(struct API*a) {
 const time_t epochs[]={-1,0,1704198896};
 for(int i=0;i<3;i++) {time_t shifted=epochs[i]+7200;struct tm t;CHECK(gmtime_r(&shifted,&t));char expected[26];CHECK(asctime_r(&t,expected));
  unsigned char actual[90];memset(actual,0xa5,sizeof actual);errno=0;CHECK(a->ctime_r(&epochs[i],(char*)actual+32)==(char*)actual+32);CHECK(!strcmp((char*)actual+32,expected));
  for(size_t j=0;j<32;j++)CHECK(actual[j]==0xa5);for(size_t j=58;j<sizeof actual;j++)CHECK(actual[j]==0xa5);
  char *b=a->ctime(&epochs[i]);CHECK(b&&!strcmp(b,expected));printf("CTIME case=%d privateGMT-2=",i);hex(b);putchar('\n');}
 return 0;
}
struct Gate {pthread_mutex_t lock;pthread_cond_t cond;int arrived,release;};
struct Worker {struct API *api;struct Gate *gate;time_t value;char *ascii;struct tm *calendar;char saved[128];struct tm savedCalendar;int failed;};
static void *worker(void *arg) {
 struct Worker*w=arg;w->ascii=w->api->ctime(&w->value);w->calendar=w->api->local(&w->value);
 if(!w->ascii||!w->calendar)w->failed=1;else {strcpy(w->saved,w->ascii);w->savedCalendar=*w->calendar;}
 pthread_mutex_lock(&w->gate->lock);++w->gate->arrived;pthread_cond_broadcast(&w->gate->cond);
 while(!w->gate->release)pthread_cond_wait(&w->gate->cond,&w->gate->lock);
 if(!w->failed&&(strcmp(w->saved,w->ascii)||memcmp(&w->savedCalendar,w->calendar,sizeof(struct tm))))w->failed=1;
 pthread_mutex_unlock(&w->gate->lock);return NULL;
}
static int tlsCase(struct API*a) {
 struct Gate g={PTHREAD_MUTEX_INITIALIZER,PTHREAD_COND_INITIALIZER,0,0};
 struct Worker one={.api=a,.gate=&g,.value=0},two={.api=a,.gate=&g,.value=1704198896};pthread_t x,y;CHECK(!pthread_create(&x,NULL,worker,&one));CHECK(!pthread_create(&y,NULL,worker,&two));
 pthread_mutex_lock(&g.lock);while(g.arrived<2)pthread_cond_wait(&g.cond,&g.lock);
 CHECK(!one.failed&&!two.failed);CHECK(one.ascii!=two.ascii&&one.calendar!=two.calendar);
 time_t mainTime=-1;char*mainASCII=a->ctime(&mainTime);struct tm*mainCalendar=a->local(&mainTime);
 CHECK(mainASCII&&mainCalendar&&mainASCII!=one.ascii&&mainASCII!=two.ascii&&mainCalendar!=one.calendar&&mainCalendar!=two.calendar);
 CHECK(!strcmp(one.saved,one.ascii)&&!strcmp(two.saved,two.ascii));CHECK(strcmp(one.ascii,two.ascii));
 g.release=1;pthread_cond_broadcast(&g.cond);pthread_mutex_unlock(&g.lock);CHECK(!pthread_join(x,NULL)&&!pthread_join(y,NULL));CHECK(!one.failed&&!two.failed);
 pthread_cond_destroy(&g.cond);pthread_mutex_destroy(&g.lock);printf("TLS_INDEPENDENT PASS threads=3 deterministic_gate=1\n");return 0;
}
static int hostSignature(char out[256]){time_t t=1704198896;struct tm b;CHECK(localtime_r(&t,&b));CHECK(strftime(out,256,"%c|%Z|%z|%s",&b)>0);return 0;}
int main(int argc,char**argv){CHECK(argc==4);struct API a={0};a.image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!a.image){fprintf(stderr,"dlopen:%s\n",dlerror());return 1;}
#define LOAD(field,name) a.field=dlsym(a.image,name);CHECK(a.field)
 LOAD(init,"test_initialize");LOAD(destroy,"test_destroy");LOAD(ascii,"test_asctime");LOAD(ascii_r,"test_asctime_r");LOAD(ctime,"test_ctime");LOAD(ctime_r,"test_ctime_r");LOAD(local,"test_localtime");
 char before[256],after[256];CHECK(!hostSignature(before));CHECK(!a.init(argv[3]));
 if(!strcmp(argv[2],"ascii"))CHECK(!asciiCases(&a));else if(!strcmp(argv[2],"ctime"))CHECK(!ctimeCases(&a));else if(!strcmp(argv[2],"tls"))CHECK(!tlsCase(&a));else return 2;
 CHECK(!a.destroy());CHECK(!hostSignature(after));CHECK(!strcmp(before,after));CHECK(!dlclose(a.image));CHECK(dlopen(argv[1],RTLD_NOLOAD|RTLD_LOCAL)==NULL);
 printf("ASCTIME_CASE %s PASS locale=%s hostTZ=UTC0 privateTZ=GMT-2\n",argv[2],argv[3]);return 0;}
