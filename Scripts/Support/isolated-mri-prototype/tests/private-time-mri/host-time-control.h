#include <locale.h>
#include <langinfo.h>
static char expectedHostTZ[16],expectedHostFormatted[256],expectedHostLocale[128],expectedHostCodeset[64];
static long expectedHostOffset;
static time_t hostTimeProbe=1705320000;
static int hostTimeGate(const char *stage) {
 struct tm value;char formatted[256];const char *tz=getenv("TZ"),*locale=setlocale(LC_ALL,NULL),*codeset=nl_langinfo(CODESET);
 int clean=tz&&locale&&codeset&&!strcmp(tz,expectedHostTZ)&&!strcmp(locale,expectedHostLocale)&&!strcmp(codeset,expectedHostCodeset)&&localtime_r(&hostTimeProbe,&value)&&value.tm_gmtoff==expectedHostOffset&&strftime(formatted,sizeof formatted,"%Y-%m-%d %H:%M:%S|%Z|%z",&value)&&!strcmp(formatted,expectedHostFormatted);
 report_printf("HOST_TIME_GATE stage=%s clean=%d expectedTZ=%s offset=%ld locale=%s codeset=%s restoreHostTimeCalls=0\n",stage,clean,expectedHostTZ,expectedHostOffset,expectedHostLocale,expectedHostCodeset);return clean;
}
static void setControlledHostTZ(const char *name,long offset,const char *stage) {
 REQUIRE(!setenv("TZ",name,1));tzset();struct tm value;REQUIRE(localtime_r(&hostTimeProbe,&value)&&value.tm_gmtoff==offset&&value.tm_year==124&&value.tm_mon==0&&value.tm_mday==15&&value.tm_hour==(offset==0?12:5));
 snprintf(expectedHostTZ,sizeof expectedHostTZ,"%s",name);expectedHostOffset=offset;
 REQUIRE(strftime(expectedHostFormatted,sizeof expectedHostFormatted,"%Y-%m-%d %H:%M:%S|%Z|%z",&value));
 const char *locale=setlocale(LC_ALL,NULL),*codeset=nl_langinfo(CODESET);REQUIRE(locale&&codeset&&!strcmp(locale,"C"));
 snprintf(expectedHostLocale,sizeof expectedHostLocale,"%s",locale);snprintf(expectedHostCodeset,sizeof expectedHostCodeset,"%s",codeset);
 report_printf("HOST_TIME_CONTROLLED_WRITE stage=%s TZ=%s offset=%ld explicitTestWrite=1 restorationCalls=0\n",stage,name,offset);
}
