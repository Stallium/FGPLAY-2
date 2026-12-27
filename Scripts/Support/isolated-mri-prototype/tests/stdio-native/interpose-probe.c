/* Independent cached-caller surrogate: ordinary Darwin headers, NO module macros. */
#include <stdio.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/uio.h>
#define CHECK(condition,code) do { if (!(condition)) return (code); } while(0)
__attribute__((visibility("default"))) int rpgmr_stdio_interpose_probe(int phase,const char *path) {
 if(phase==0){
  CHECK(fileno(stdin)==0 && fileno(stdout)==1 && fileno(stderr)==2,10);
  printf("folded-printf\n"); /* Ignored return permits -O2 printf→puts; bytes checked by host runner. */
  CHECK(fprintf(stderr,"fprintf-stderr=%d\n",phase+17)>0,12);
  errno=ENOENT;perror("perror-probe");CHECK(errno==ENOENT,13);
  CHECK(write(1,"raw-out\n",8)==8 && write(2,"raw-err\n",8)==8,14);
  struct iovec vectors[]={{"vector-",7},{"out\n",4}};
  CHECK(writev(1,vectors,2)==11,15);
  char a[3]={0},b[4]={0};struct iovec readers[]={{a,2},{b,3}};
  CHECK(lseek(0,0,SEEK_SET)==0 && readv(0,readers,2)==5 && !strcmp(a,"G4") && !strcmp(b,"2 w"),16);
  CHECK(lseek(0,0,SEEK_SET)==0,17);char byte;
  CHECK(read(0,&byte,1)==1 && byte=='G' && lseek(0,0,SEEK_SET)==0,18);
  CHECK(getchar()=='G',19);int value=0;char word[5]={0};
  CHECK(scanf("%d %4s",&value,word)==2 && value==42 && !strcmp(word,"word"),20);
  struct stat actual,expected;CHECK(fstat(1,&actual)==0 && stat(path,&expected)==0 && actual.st_dev==expected.st_dev && actual.st_ino==expected.st_ino,21);
  errno=0;CHECK(isatty(0)==0 && errno==ENOTTY,22);
  CHECK(fflush(NULL)==0,23);return 0;
 }
 if(phase==1){
  CHECK(close(1)==0,30);errno=0;CHECK(write(1,"BAD",3)==-1 && errno==EBADF,31);
  CHECK(freopen(path,"w+",stdout)==stdout && fileno(stdout)==1,32);
  CHECK(fputs("reopened\n",stdout)>=0 && fflush(stdout)==0,33);
  CHECK(dup2(1,2)==2 && fileno(stderr)==2,34);
  CHECK(fprintf(stderr,"dup2-stderr=%d\n",phase)>0,35);
  int copy=dup(1);CHECK(copy>=3,36);CHECK(write(copy,"duplicate\n",10)==10 && close(copy)==0,37);
  CHECK(fclose(stdout)==0,38);errno=0;CHECK(write(1,"BAD",3)==-1 && errno==EBADF,39);
  CHECK(freopen(path,"a+",stdout)==stdout && fileno(stdout)==1,40);
  CHECK(puts("after-fclose-reopen")>=0 && fflush(NULL)==0,41);
  return 0;
 }
 return 99;
}
