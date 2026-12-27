#include "session-time-zone.h"
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL line=%d errno=%d condition=%s\n",__LINE__,errno,#x);return 1;} } while(0)
static const char *dst="EST5EDT,M3.2.0/2,M11.1.0/2";
static time_t winter=1704196800,summer=1719921600;
static int fdcount(void){int count=0;for(int i=0;i<512;i++)if(fcntl(i,F_GETFD)>=0)count++;return count;}
static int contexts(void){
 RPGMRTimeZone *a=rpgmr_time_zone_create("UTC0"),*b=rpgmr_time_zone_create(dst);CHECK(a&&b);struct tm t,old;
 CHECK(rpgmr_time_zone_localtime(a,NULL,&winter,&t)==&t&&t.tm_hour==12&&t.tm_gmtoff==0&&t.tm_wday==2);
 CHECK(rpgmr_time_zone_localtime(b,NULL,&winter,&old)==&old&&old.tm_hour==7&&old.tm_gmtoff==-18000&&old.tm_wday==2&&old.tm_isdst==0);
 CHECK(rpgmr_time_zone_localtime(b,NULL,&summer,&t)==&t&&t.tm_hour==8&&t.tm_gmtoff==-14400&&t.tm_isdst==1&&t.tm_wday==2);
 struct tm copy=t;CHECK(rpgmr_time_zone_mktime(b,NULL,&copy)==summer&&copy.tm_wday==2);
 CHECK(rpgmr_time_zone_select(a,"GMT+5")==0);CHECK(rpgmr_time_zone_localtime(a,"GMT+5",&winter,&t)&&t.tm_gmtoff==-18000);
 CHECK(rpgmr_time_zone_localtime(a,NULL,&winter,&t)&&t.tm_gmtoff==0); /* NULL reselects explicit default */
 CHECK(rpgmr_time_zone_localtime(b,NULL,&summer,&t)&&t.tm_gmtoff==-14400);
 rpgmr_time_zone_destroy(a);rpgmr_time_zone_destroy(b);return 0;
}
static int host_state(void){
 CHECK(setenv("TZ","GMT-3",1)==0);tzset();struct tm before,after;char text1[160],text2[160];time_t t=winter;
 CHECK(localtime_r(&t,&before));CHECK(strftime(text1,sizeof text1,"%a %A %Y-%m-%d %H:%M:%S %Z %z",&before)>0);
 char names[2][64];snprintf(names[0],sizeof names[0],"%s",tzname[0]);snprintf(names[1],sizeof names[1],"%s",tzname[1]);
 RPGMRTimeZone *z=rpgmr_time_zone_create(dst);CHECK(z);struct tm private;
 for(int i=0;i<100;i++)CHECK(rpgmr_time_zone_localtime(z,i%2?"UTC0":dst,&t,&private));
 CHECK(!strcmp(getenv("TZ"),"GMT-3"));CHECK(!strcmp(names[0],tzname[0])&&!strcmp(names[1],tzname[1]));
 CHECK(localtime_r(&t,&after));CHECK(strftime(text2,sizeof text2,"%a %A %Y-%m-%d %H:%M:%S %Z %z",&after)>0);CHECK(!strcmp(text1,text2));
 CHECK(setenv("TZ","GMT+5",1)==0);tzset();CHECK(localtime_r(&t,&after)&&after.tm_gmtoff==-18000);
 CHECK(rpgmr_time_zone_localtime(z,NULL,&summer,&private)&&private.tm_gmtoff==-14400&&private.tm_hour==8);
 CHECK(!strcmp(getenv("TZ"),"GMT+5"));rpgmr_time_zone_destroy(z);CHECK(localtime_r(&t,&after)&&after.tm_gmtoff==-18000);return 0;
}
static int name_lifetime(void){
 RPGMRTimeZone*z=rpgmr_time_zone_create(dst);CHECK(z);struct tm saved,t;CHECK(rpgmr_time_zone_localtime(z,NULL,&summer,&saved));const char *pointer=saved.tm_zone;char original[64];snprintf(original,sizeof original,"%s",pointer);
 for(int i=0;i<1000;i++){char name[64];snprintf(name,sizeof name,"<N%03d>0",i);CHECK(rpgmr_time_zone_localtime(z,name,&winter,&t));CHECK(!strcmp(saved.tm_zone,original));CHECK(saved.tm_zone==pointer);}
 CHECK(rpgmr_time_zone_localtime(z,NULL,&summer,&t));CHECK(t.tm_zone==pointer&&!strcmp(t.tm_zone,"EDT"));rpgmr_time_zone_destroy(z);return 0;
}
static int utc_minus_one(void){
 RPGMRTimeZone*z=rpgmr_time_zone_create(dst);CHECK(z);struct tm t;time_t minus=-1;
 CHECK(rpgmr_time_zone_gmtime(z,&minus,&t)&&t.tm_year==69&&t.tm_mon==11&&t.tm_mday==31&&t.tm_hour==23&&t.tm_min==59&&t.tm_sec==59&&t.tm_wday==3&&t.tm_gmtoff==0);
 errno=0;CHECK(rpgmr_time_zone_timegm(z,&t)==(time_t)-1&&t.tm_wday==3&&t.tm_gmtoff==0);
 CHECK(rpgmr_time_zone_localtime(z,"UTC0",&minus,&t)&&t.tm_wday==3);errno=0;CHECK(rpgmr_time_zone_mktime(z,"UTC0",&t)==(time_t)-1&&t.tm_wday==3);
 CHECK(rpgmr_time_zone_gmtime(z,&winter,&t)&&t.tm_hour==12&&t.tm_wday==2);CHECK(rpgmr_time_zone_timegm(z,&t)==winter);
 rpgmr_time_zone_destroy(z);return 0;
}
static int invalid_recovery(void){
 const char *bad=":/rpgmr-nonexistent-technical-fixture-20261003/zone";RPGMRTimeZone*z=rpgmr_time_zone_create(dst);CHECK(z);struct tm sentinel;memset(&sentinel,0x5a,sizeof sentinel);struct tm out=sentinel;
 errno=0;CHECK(rpgmr_time_zone_select(z,bad)==-1&&errno!=0);
 errno=0;CHECK(!rpgmr_time_zone_localtime(z,bad,&summer,&out)&&errno!=0);CHECK(!memcmp(&out,&sentinel,sizeof out));
 struct tm calendar={0};calendar.tm_year=124;calendar.tm_mon=6;calendar.tm_mday=2;calendar.tm_hour=12;calendar.tm_isdst=-1;struct tm original=calendar;
 errno=0;CHECK(rpgmr_time_zone_mktime(z,bad,&calendar)==(time_t)-1&&errno!=0);CHECK(!memcmp(&calendar,&original,sizeof calendar));
 CHECK(rpgmr_time_zone_localtime(z,NULL,&summer,&out)&&out.tm_gmtoff==-14400);CHECK(rpgmr_time_zone_select(z,"UTC0")==0);CHECK(rpgmr_time_zone_localtime(z,"UTC0",&summer,&out)&&out.tm_gmtoff==0);
 rpgmr_time_zone_destroy(z);errno=0;CHECK(!rpgmr_time_zone_create(bad)&&errno!=0);CHECK(!rpgmr_time_zone_create(NULL)&&errno==EINVAL);return 0;
}
struct Worker{RPGMRTimeZone *zone;const char*name;int failed;};
static void*worker(void*opaque){struct Worker*w=opaque;for(int i=0;i<2000;i++){struct tm t;time_t epoch=i%2?winter:summer;long offset=!strcmp(w->name,"UTC0")?0:(i%2?-18000:-14400);if(!rpgmr_time_zone_localtime(w->zone,w->name,&epoch,&t)||t.tm_gmtoff!=offset||t.tm_wday!=2){w->failed=1;break;}if(rpgmr_time_zone_mktime(w->zone,w->name,&t)!=epoch){w->failed=2;break;}}return NULL;}
static int concurrency(int shared){RPGMRTimeZone*a=rpgmr_time_zone_create("UTC0"),*b=shared?a:rpgmr_time_zone_create(dst);CHECK(a&&b);struct Worker wa={a,"UTC0",0},wb={b,dst,0};pthread_t ta,tb;CHECK(!pthread_create(&ta,NULL,worker,&wa));CHECK(!pthread_create(&tb,NULL,worker,&wb));CHECK(!pthread_join(ta,NULL)&&!pthread_join(tb,NULL));CHECK(!wa.failed&&!wb.failed);if(!shared)rpgmr_time_zone_destroy(b);rpgmr_time_zone_destroy(a);return 0;}
static int cleanup(void){int baseline=fdcount();for(int i=0;i<200;i++){RPGMRTimeZone*z=rpgmr_time_zone_create(dst);CHECK(z);struct tm t;CHECK(rpgmr_time_zone_localtime(z,NULL,&summer,&t));CHECK(rpgmr_time_zone_select(z,"UTC0")==0);errno=EDOM;rpgmr_time_zone_destroy(z);CHECK(errno==EDOM);}CHECK(fdcount()==baseline);return 0;}
__attribute__((visibility("default"))) int probe_run(const char*name){int result;
 if(!strcmp(name,"contexts"))result=contexts();else if(!strcmp(name,"host-state"))result=host_state();else if(!strcmp(name,"name-lifetime"))result=name_lifetime();else if(!strcmp(name,"utc-minus-one"))result=utc_minus_one();else if(!strcmp(name,"invalid-recovery"))result=invalid_recovery();else if(!strcmp(name,"same-context-workers"))result=concurrency(1);else if(!strcmp(name,"different-context-workers"))result=concurrency(0);else if(!strcmp(name,"cleanup"))result=cleanup();else return 2;
 if(!result)printf("TIME_ZONE_CASE %s PASS\n",name);return result;
}
