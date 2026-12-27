/* Child-only oracle/candidate; inherited environment is fixture-only. */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <locale.h>
#include <xlocale.h>
#include "session-time-format.h"
static const time_t dates[] = {0,1704198896,1719923696};
static void signature(char output[3][256]) {
    memset(output,0,3*256);
    for (int i=0;i<3;i++) {struct tm t; assert(localtime_r(&dates[i],&t));
        assert(strftime(output[i],256,"%c|%Z|%z|%s",&t)>0);}
}
static void checkedBuffers(RPGMRTimeFormat *f,RPGMRTimeZone *z,const char *name,
                          const char *pattern,const struct tm *t,const char *full,size_t length) {
    unsigned char bytes[8256]; const size_t caps[]={0,1,length+1,length};
    for (unsigned i=0;i<4;i++) {
        size_t cap=caps[i]; assert(cap<8192); memset(bytes,0xa5,sizeof(bytes));
        size_t n=rpgmr_time_format(f,z,name,(char *)bytes+32,cap,pattern,t);
        for (size_t j=0;j<32;j++) assert(bytes[j]==0xa5);
        for (size_t j=32+cap;j<sizeof(bytes);j++) assert(bytes[j]==0xa5);
        if (cap==length+1 && cap>0) {assert(n==length);assert(!memcmp(bytes+32,full,length+1));}
        else assert(n==0);
    }
    assert(rpgmr_time_format(f,z,name,NULL,0,pattern,t)==0);
}
static void emit(int d,int index,int nullzone,size_t n,const char *text) {
    printf("%d\t%d\t%d\t%zu\t",d,index,nullzone,n);
    for(size_t j=0;j<n;j++) printf("%02x",(unsigned char)text[j]);
    putchar('\n');
}
int main(int argc,char **argv) {
    assert(argc==5);int actual=!strcmp(argv[1],"candidate");
    assert(actual||!strcmp(argv[1],"oracle"));
    char before[3][256],after[3][256]; signature(before);
    locale_t loc=newlocale(LC_ALL_MASK,argv[2],NULL);assert(loc);
    RPGMRTimeFormat *format=actual?rpgmr_time_format_create(argv[2]):NULL;
    RPGMRTimeZone *zone=actual?rpgmr_time_zone_create(argv[3]):NULL;
    assert(!actual || (format && zone));
    FILE *list=fopen(argv[4],"r");assert(list);
    char patterns[512][128];int count=0;
    while(count<512&&fgets(patterns[count],128,list)){patterns[count][strcspn(patterns[count],"\r\n")]=0;count++;}
    assert(!ferror(list));assert(feof(list));fclose(list);
    for(int d=0;d<3;d++) {
        struct tm input; assert(actual?rpgmr_time_zone_localtime(zone,argv[3],&dates[d],&input):localtime_r(&dates[d],&input));
        for(int i=0;i<count;i++) for(int nullzone=0;nullzone<2;nullzone++) {
            struct tm t=input;if(nullzone)t.tm_zone=NULL;struct tm unchanged=t;
            char output[8192];memset(output,0, sizeof(output));
            size_t n=actual?rpgmr_time_format(format,zone,argv[3],output,sizeof(output),patterns[i],&t):strftime_l(output,sizeof(output),patterns[i],&t,loc);
            assert(n<sizeof(output));assert(!memcmp(&t,&unchanged,sizeof(t)));
            if(actual)checkedBuffers(format,zone,argv[3],patterns[i],&t,output,n);
            emit(d,i,nullzone,n,output);
        }
    }
    if(actual){rpgmr_time_format_destroy(format);rpgmr_time_zone_destroy(zone);}
    freelocale(loc);signature(after);assert(!memcmp(before,after,sizeof(before)));
    fprintf(stderr,"TIME_FORMAT_CHILD PASS host_state=unchanged formats=%d dates=3 nullzone=2\n",count);
    return 0;
}
