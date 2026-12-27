/* Disposable host oracle: module is NEVER linked into this executable. */
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <dlfcn.h>
#include <pthread.h>
#include <crt_externs.h>
#define KEY "RPGMR_ENV_NATIVE_OWNED"
#define NEW "RPGMR_ENV_NATIVE_NEW"
#define KEEP "RPGMR_ENV_NATIVE_KEEP"
#define REQUIRE(c) do { if(!(c)){fprintf(stderr,"FAIL line=%d expression=%s errno=%d\n",__LINE__,#c,errno);return 1;} } while(0)
typedef struct RPGMREnvironmentRead RPGMREnvironmentRead;
typedef struct API {
 int (*initialize)(const char *const *,size_t);
 void (*destroy)(void);
 char *(*get)(const char *);
 int (*set)(const char *,const char *,int);
 int (*unset)(const char *);
 int (*put)(char *);
 char **(*entries)(void);
 char **(*direct_entries)(void);
 RPGMREnvironmentRead *(*read)(RPGMREnvironmentRead *,const char *);
 char **(*read_entries)(RPGMREnvironmentRead *);
 void (*read_release)(void *);
} API;
static API a;
static int bind_api(void *h) {
 a.initialize=dlsym(h,"rpgmr_session_environment_initialize");
 a.destroy=dlsym(h,"rpgmr_session_environment_destroy");
 a.get=dlsym(h,"fixture_get");a.set=dlsym(h,"fixture_set");
 a.unset=dlsym(h,"fixture_unset");a.put=dlsym(h,"fixture_put");a.entries=dlsym(h,"fixture_entries");
 a.direct_entries=dlsym(h,"fixture_direct_entries");
 a.read=dlsym(h,"rpgmr_session_environment_read");
 a.read_entries=dlsym(h,"rpgmr_session_environment_read_entries");
 a.read_release=dlsym(h,"rpgmr_session_environment_read_release");
 return a.initialize&&a.destroy&&a.get&&a.set&&a.unset&&a.put&&a.entries&&a.direct_entries&&a.read&&a.read_entries&&a.read_release;
}
static int baseline(void) {
 const char *snapshot[]={KEY "=SESSION0",KEEP "=KEEP0"};
 return a.initialize(snapshot,2);
}
static int host_intact(void) {
 return getenv(KEY)&&!strcmp(getenv(KEY),"HOST1")&&getenv(NEW)&&!strcmp(getenv(NEW),"HOST_NEW")&&!getenv(KEEP);
}
static void *host_writer(void *unused) {
 (void)unused;
 int result=setenv(KEY,"HOST1",1)||setenv(NEW,"HOST_NEW",1)||unsetenv(KEEP);
 return (void *)(long)result;
}
static void *session_writer(void *unused) {
 (void)unused;char long_value[8193];memset(long_value,'X',sizeof(long_value)-1);long_value[8192]=0;
 for(int i=0;i<1000;i++) {
  if(a.set(KEY,long_value,1)||a.unset(KEY)||a.set(KEY,"OTHER",1))return (void *)1;
  char *v=a.get(KEY);if(!v||strcmp(v,"OTHER"))return (void *)2;
 }
 return NULL;
}
static int snapshot_table_matches(RPGMREnvironmentRead *read) {
 char **table=a.read_entries(read);
 return table && table[0] && table[1] && !table[2]
     && !strcmp(table[0],KEY "=SESSION0") && !strcmp(table[1],KEEP "=KEEP0");
}
static int named_matches(RPGMREnvironmentRead *read,const char *value) {
 char **table=a.read_entries(read);
 return table && (value ? table[0] && !strcmp(table[0],value) && !table[1] : !table[0]);
}
typedef struct MutationGate {
 pthread_mutex_t mutex;
 pthread_cond_t condition;
 int paused, resume, completed;
} MutationGate;
static void *snapshot_writer(void *argument) {
 MutationGate *gate=argument;
 char value[8193];memset(value,'X',8192);value[8192]=0;
 for(int i=0;i<1000;i++) {
  if(a.set(KEY,value,1)||a.unset(KEY)||a.set(KEY,"OTHER",1))return (void *)1;
  if(i==499) {
   if(pthread_mutex_lock(&gate->mutex))return (void *)2;
   gate->paused=1;
   if(pthread_cond_signal(&gate->condition))return (void *)3;
   while(!gate->resume)if(pthread_cond_wait(&gate->condition,&gate->mutex))return (void *)4;
   if(pthread_mutex_unlock(&gate->mutex))return (void *)5;
  }
 }
 gate->completed=1000;return NULL;
}
static int snapshot_concurrent(int release_explicitly) {
 RPGMREnvironmentRead *table=a.read(NULL,NULL);REQUIRE(table);
 RPGMREnvironmentRead *head=a.read(table,KEY);REQUIRE(head);
 REQUIRE(snapshot_table_matches(table)&&named_matches(head,"SESSION0"));
 MutationGate gate={PTHREAD_MUTEX_INITIALIZER,PTHREAD_COND_INITIALIZER,0,0,0};
 pthread_t worker;void *status;
 REQUIRE(pthread_create(&worker,NULL,snapshot_writer,&gate)==0);
 REQUIRE(pthread_mutex_lock(&gate.mutex)==0);
 while(!gate.paused)REQUIRE(pthread_cond_wait(&gate.condition,&gate.mutex)==0);
 // The writer has mutated 500 times and is still live. Only immutable reads.
 REQUIRE(snapshot_table_matches(table)&&named_matches(head,"SESSION0"));
 gate.resume=1;REQUIRE(pthread_cond_signal(&gate.condition)==0);
 REQUIRE(pthread_mutex_unlock(&gate.mutex)==0);
 REQUIRE(pthread_join(worker,&status)==0&&status==NULL&&gate.completed==1000);
 REQUIRE(pthread_cond_destroy(&gate.condition)==0&&pthread_mutex_destroy(&gate.mutex)==0);
 REQUIRE(snapshot_table_matches(table)&&named_matches(head,"SESSION0"));
 RPGMREnvironmentRead *current=a.read(NULL,KEY);REQUIRE(current&&named_matches(current,"OTHER"));
 a.read_release(current);
 if(release_explicitly)a.read_release(head);
 // Otherwise the final destroy below must reclaim both outstanding reads.
 printf("ENV_SNAPSHOT_MUTATIONS completed=1000 paused=500 explicit_release=%d\n",release_explicitly);
 return 0;
}
static int run_case(const char *name) {
 if(!strcmp(name,"invalid-init")) {
  const char *bad[]={"VALID=YES","BROKEN"};
  errno=0;REQUIRE(a.initialize(NULL,1)==-1&&errno==EINVAL);
  errno=0;REQUIRE(a.initialize(bad,2)==-1&&errno==EINVAL);
  const char *badnull[]={NULL};errno=0;REQUIRE(a.initialize(badnull,1)==-1&&errno==EINVAL);
  const char *empty[]={"=BAD"};errno=0;REQUIRE(a.initialize(empty,1)==-1&&errno==EINVAL);
  REQUIRE(baseline()==0);REQUIRE(!strcmp(a.get(KEY),"SESSION0"));
 } else if(!strcmp(name,"empty-init")) {
  REQUIRE(a.initialize(NULL,0)==0);REQUIRE(a.entries()[0]==NULL);REQUIRE(a.get(KEY)==NULL);
  REQUIRE(a.set(KEY,"EMPTY_THEN_SET",1)==0);REQUIRE(!strcmp(a.get(KEY),"EMPTY_THEN_SET"));
 } else if(!strcmp(name,"deepcopy")) {
  char *one=strdup(KEY "=SESSION0"),*two=strdup(KEEP "=KEEP0");REQUIRE(one&&two);
  const char *entries[]={one,two};REQUIRE(a.initialize(entries,2)==0);
  memset(one,'Z',strlen(one));memset(two,'Z',strlen(two));free(one);free(two);
  REQUIRE(!strcmp(a.get(KEY),"SESSION0"));REQUIRE(!strcmp(a.get(KEEP),"KEEP0"));
  errno=0;REQUIRE(a.initialize(NULL,0)==-1&&errno==EALREADY);
 } else {
  REQUIRE(baseline()==0);
  if(!strcmp(name,"snapshot-table")) {
   RPGMREnvironmentRead *read=a.read(NULL,NULL);REQUIRE(read&&snapshot_table_matches(read));
   REQUIRE(a.set(KEY,"CHANGED",1)==0&&a.unset(KEEP)==0);
   REQUIRE(snapshot_table_matches(read));
   RPGMREnvironmentRead *current=a.read(NULL,NULL);REQUIRE(current);
   char **table=a.read_entries(current);REQUIRE(table[0]&&!strcmp(table[0],KEY "=CHANGED")&&!table[1]);
   REQUIRE(snapshot_table_matches(read));
   a.read_release(current);a.read_release(read);a.read_release(NULL);
  } else if(!strcmp(name,"snapshot-named")) {
   REQUIRE(a.set(NEW,"",1)==0);
   RPGMREnvironmentRead *present=a.read(NULL,KEY),*empty=a.read(NULL,NEW),*missing=a.read(NULL,"RPGMR_ENV_NATIVE_ABSENT");
   REQUIRE(present&&empty&&missing);
   REQUIRE(named_matches(present,"SESSION0")&&named_matches(empty,"")&&named_matches(missing,NULL));
   REQUIRE(a.set(KEY,"CHANGED",1)==0&&a.set(NEW,"NONEMPTY",1)==0);
   REQUIRE(named_matches(present,"SESSION0")&&named_matches(empty,"")&&named_matches(missing,NULL));
   a.read_release(empty);a.read_release(present);a.read_release(missing);
  } else if(!strcmp(name,"snapshot-chain")) {
   RPGMREnvironmentRead *outer=a.read(NULL,NULL);REQUIRE(outer);
   RPGMREnvironmentRead *middle=a.read(outer,KEY);REQUIRE(middle);
   REQUIRE(a.set(KEY,"REENTERED",1)==0);
   RPGMREnvironmentRead *head=a.read(middle,KEY);REQUIRE(head);
   REQUIRE(snapshot_table_matches(outer)&&named_matches(middle,"SESSION0")&&named_matches(head,"REENTERED"));
   REQUIRE(a.unset(KEY)==0);
   REQUIRE(snapshot_table_matches(outer)&&named_matches(middle,"SESSION0")&&named_matches(head,"REENTERED"));
   a.read_release(head); // Head owns the chain; never release its ancestors again.
   RPGMREnvironmentRead *after=a.read(NULL,KEY);REQUIRE(after&&named_matches(after,NULL));a.read_release(after);
  } else if(!strcmp(name,"snapshot-concurrent-release")) {
   REQUIRE(snapshot_concurrent(1)==0);
  } else if(!strcmp(name,"snapshot-concurrent-destroy")) {
   REQUIRE(snapshot_concurrent(0)==0);
  } else if(!strcmp(name,"private-binding")) {
   REQUIRE(!strcmp(getenv(KEY),"HOST0"));REQUIRE(!strcmp(a.get(KEY),"SESSION0"));
   REQUIRE(*_NSGetEnviron()!=a.entries());
   REQUIRE(a.direct_entries()==a.entries());
   REQUIRE(a.set(KEY,"PRIVATE",1)==0);REQUIRE(!strcmp(getenv(KEY),"HOST0"));
   REQUIRE(a.unset(KEEP)==0);REQUIRE(!strcmp(getenv(KEEP),"HOST_KEEP"));
   Dl_info private_info,host_info;REQUIRE(dladdr((void *)a.get,&private_info));REQUIRE(dladdr((void *)getenv,&host_info));
   REQUIRE(private_info.dli_fbase!=host_info.dli_fbase);
  } else if(!strcmp(name,"host-interleave")) {
   pthread_t t;void *status;REQUIRE(pthread_create(&t,NULL,host_writer,NULL)==0);REQUIRE(pthread_join(t,&status)==0&&status==NULL);
   REQUIRE(host_intact());REQUIRE(!strcmp(a.get(KEY),"SESSION0"));REQUIRE(!strcmp(a.get(KEEP),"KEEP0"));REQUIRE(a.get(NEW)==NULL);
   REQUIRE(a.set(KEY,"GUEST",1)==0);REQUIRE(a.unset(KEEP)==0);REQUIRE(a.set(NEW,"GUEST_NEW",1)==0);REQUIRE(host_intact());
  } else if(!strcmp(name,"set-unset")) {
   REQUIRE(a.set(KEY,"IGNORED",0)==0);REQUIRE(!strcmp(a.get(KEY),"SESSION0"));
   REQUIRE(a.set(KEY,"",1)==0);REQUIRE(!strcmp(a.get(KEY),""));
   char key[]="RPGMR_ENV_NATIVE_COPY",value[]="VALUE";REQUIRE(a.set(key,value,1)==0);memset(value,'X',5);memset(key,'Y',sizeof(key)-1);
   REQUIRE(!strcmp(a.get("RPGMR_ENV_NATIVE_COPY"),"VALUE"));
   REQUIRE(a.unset(KEY)==0&&a.get(KEY)==NULL);REQUIRE(a.unset(KEY)==0);
   for(int i=0;i<200;i++){char k[64],v[64];snprintf(k,sizeof(k),"RPGMR_ENV_NATIVE_%d",i);snprintf(v,sizeof(v),"V%d",i);REQUIRE(a.set(k,v,1)==0);}
   for(int i=0;i<200;i++){char k[64],v[64];snprintf(k,sizeof(k),"RPGMR_ENV_NATIVE_%d",i);snprintf(v,sizeof(v),"V%d",i);REQUIRE(!strcmp(a.get(k),v));REQUIRE(a.unset(k)==0);}
  } else if(!strcmp(name,"put-mutable")) {
   static char entry[]=KEY "=MUTABLE0";
   REQUIRE(a.put(entry)==0);REQUIRE(!strcmp(a.get(KEY),"MUTABLE0"));
   memcpy(strchr(entry,'=')+1,"MUTABLE1",8);REQUIRE(!strcmp(a.get(KEY),"MUTABLE1"));
   REQUIRE(a.put(entry)==0);REQUIRE(a.set(KEY,"COPIED",1)==0);REQUIRE(strstr(entry,"MUTABLE1")!=NULL);
   char remove[]=KEY;REQUIRE(a.put(remove)==0&&a.get(KEY)==NULL);
  } else if(!strcmp(name,"tls-stability")) {
   char *saved=a.get(KEY);REQUIRE(saved&&!strcmp(saved,"SESSION0"));
   pthread_t t;void *status;REQUIRE(pthread_create(&t,NULL,session_writer,NULL)==0);REQUIRE(pthread_join(t,&status)==0&&status==NULL);
   REQUIRE(!strcmp(saved,"SESSION0"));REQUIRE(!strcmp(a.get(KEY),"OTHER"));
  } else if(!strcmp(name,"invalid-operations")) {
   const char *invalid[]={NULL,"","A=B"};
   for(size_t i=0;i<3;i++) {
    errno=0;REQUIRE(a.get(invalid[i])==NULL&&errno==EINVAL);
    errno=0;REQUIRE(a.set(invalid[i],"VALUE",1)==-1&&errno==EINVAL);
    errno=0;REQUIRE(a.unset(invalid[i])==-1&&errno==EINVAL);
   }
   errno=0;REQUIRE(a.set(KEY,NULL,1)==-1&&errno==EINVAL);
   char empty[]="",equals[]="=VALUE";errno=0;REQUIRE(a.put(NULL)==-1&&errno==EINVAL);errno=0;REQUIRE(a.put(empty)==-1&&errno==EINVAL);errno=0;REQUIRE(a.put(equals)==-1&&errno==EINVAL);
   REQUIRE(!strcmp(a.get(KEY),"SESSION0"));
  } else {fprintf(stderr,"Unknown case\n");return 2;}
 }
 a.destroy();a.destroy();
 errno=0;REQUIRE(a.get(KEY)==NULL&&errno==EINVAL);
 errno=0;REQUIRE(a.set(KEY,"LATE",1)==-1&&errno==EINVAL);
 errno=0;REQUIRE(a.unset(KEY)==-1&&errno==EINVAL);
 errno=0;REQUIRE(a.initialize(NULL,0)==-1&&errno==EALREADY);
 if(!strncmp(name,"snapshot-",9)) {
  errno=0;REQUIRE(a.read(NULL,NULL)==NULL&&errno==EINVAL);
  a.read_release(NULL);
 } else REQUIRE(a.entries()[0]==NULL);
 if(!strcmp(name,"host-interleave"))REQUIRE(host_intact());
 printf("ENV_NATIVE_PASS case=%s\n",name);return 0;
}
int main(int argc,char **argv) {
 if(argc!=3)return 2;
 REQUIRE(setenv(KEY,"HOST0",1)==0&&setenv(KEEP,"HOST_KEEP",1)==0&&unsetenv(NEW)==0);
 void *h=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!h){fprintf(stderr,"%s\n",dlerror());return 3;}
 REQUIRE(bind_api(h));int result=run_case(argv[2]);if(result)return result;
 REQUIRE(dlclose(h)==0);
 // Native modules should unload; do not infer unload from dlclose return.
 void *remaining=dlopen(argv[1],RTLD_NOW|RTLD_NOLOAD);if(remaining){dlclose(remaining);fprintf(stderr,"FAIL module remains loaded\n");return 4;}
 printf("ENV_NATIVE_UNLOAD noLoad=0\n");return 0;
}
