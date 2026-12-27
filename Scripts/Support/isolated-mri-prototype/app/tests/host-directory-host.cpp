// Real prototype headers; only disposable macOS processes and owned temp dirs.
#include "host-directory.h"
#include "session-scope.h"
#include <cassert>
#include <cstdio>
#include <string>
#include <vector>
#include <algorithm>
#include <sys/resource.h>
#include <limits.h>
static int reportFD=-1;
static std::string root;
static std::string path(const char *name) {return root+"/"+name;}
static std::string cwd() {char b[PATH_MAX];assert(getcwd(b,sizeof(b)));return b;}
static void enter(const char *name) {assert(!chdir(path(name).c_str()));}
static bool sameIdentity(int fd,const char *name) {struct stat a{},b{};return !fstat(fd,&a) && !stat(path(name).c_str(),&b) && a.st_dev==b.st_dev && a.st_ino==b.st_ino && S_ISDIR(a.st_mode);}
static std::vector<int> openFDs() {std::vector<int> v;for(int i=0;i<256;++i)if(fcntl(i,F_GETFD)>=0)v.push_back(i);return v;}
static int captureFD(RPGMRHostDirectory &d) {
 auto before=openFDs();assert(d.capture());auto after=openFDs();int found=-1,count=0;
 for(int fd:after)if(std::find(before.begin(),before.end(),fd)==before.end()){found=fd;++count;}
 assert(count==1 && found>=3 && sameIdentity(found,"host"));assert(fcntl(found,F_GETFD)&FD_CLOEXEC);return found;
}
static void early() {enter("host");RPGMRHostDirectory d;captureFD(d);enter("A");assert(d.restore(true));assert(cwd()==path("host") && d.error()==0);assert(d.restore(true));}
static void doubleCapture() {enter("host");RPGMRHostDirectory d;int fd=captureFD(d);enter("A");assert(d.capture());assert(sameIdentity(fd,"host"));assert(d.restore(true));assert(cwd()==path("host"));assert(!d.capture() && d.error()==EALREADY);}
static void sessions() {enter("host");{RPGMRHostDirectory a;captureFD(a);enter("A");assert(a.restore(true));assert(cwd()==path("host"));}{RPGMRHostDirectory b;captureFD(b);enter("B");assert(b.restore(true));assert(cwd()==path("host"));}dprintf(reportFD,"OBSERVED two_independent_host_objects_A_B_restored=1\n");}
static void renamed() {enter("host");RPGMRHostDirectory d;int fd=captureFD(d);struct stat identity{};assert(!fstat(fd,&identity));enter("A");assert(!rename(path("host").c_str(),path("host-renamed").c_str()));assert(d.restore(true));struct stat now{};assert(!stat(".",&now));assert(now.st_dev==identity.st_dev && now.st_ino==identity.st_ino);assert(cwd()==path("host-renamed"));}
static void retry() {enter("host");RPGMRHostDirectory d;captureFD(d);enter("A");assert(!d.restore(false) && d.error()==EBUSY);assert(cwd()==path("A"));assert(d.restore(true));assert(cwd()==path("host") && d.error()==0);}
static void destructorNoRestore() {enter("host");int fd;{RPGMRHostDirectory d;fd=captureFD(d);enter("A");}assert(cwd()==path("A"));assert(fcntl(fd,F_GETFD)==-1 && errno==EBADF);}
static void standardClosed(int selected) {
 enter("host");for(int fd=0;fd<3;++fd)if(selected<0 || selected==fd)assert(!close(fd));
 auto stillClosed=[&] {for(int fd=0;fd<3;++fd)if(selected<0 || selected==fd){errno=0;assert(fcntl(fd,F_GETFD)==-1 && errno==EBADF);}};
 {RPGMRHostDirectory d;captureFD(d);stillClosed();enter("A");assert(d.restore(true));assert(cwd()==path("host"));stillClosed();}stillClosed();
 dprintf(reportFD,"OBSERVED closed_standard_fds_stay_closed_at_capture_restore_destructor=1 selected=%d\n",selected);
}
static void closedBackup() {enter("host");RPGMRHostDirectory d;int fd=captureFD(d);enter("A");assert(!close(fd));assert(!d.restore(true));assert(d.error()==EBADF && cwd()==path("A"));dprintf(reportFD,"OBSERVED closed_backup_returns_false_EBADF_no_abort=1\n");}
static int replaceWithForeign(int fd) {
 assert(!close(fd));int foreign=open(path("foreign").c_str(),O_RDONLY|O_DIRECTORY|O_CLOEXEC);assert(foreign>=0);
 if(foreign!=fd){assert(dup2(foreign,fd)==fd);assert(!close(foreign));foreign=fd;}
 assert(sameIdentity(foreign,"foreign"));return foreign;
}
static void staleBackup() {enter("host");int foreign;{RPGMRHostDirectory d;int fd=captureFD(d);enter("A");foreign=replaceWithForeign(fd);assert(!d.restore(true) && d.error()==ESTALE);assert(cwd()==path("A"));assert(sameIdentity(foreign,"foreign"));}assert(sameIdentity(foreign,"foreign"));assert(!close(foreign));dprintf(reportFD,"OBSERVED replaced_backup_returns_false_ESTALE_foreign_stays_open=1\n");}
static void fdExhaustion() {
 enter("host");struct rlimit original{};assert(!getrlimit(RLIMIT_NOFILE,&original));auto limited=original;limited.rlim_cur=std::min<rlim_t>(original.rlim_cur,96);assert(!setrlimit(RLIMIT_NOFILE,&limited));
 std::vector<int> owned;int fd;while((fd=open("/dev/null",O_RDONLY|O_CLOEXEC))>=0)owned.push_back(fd);assert(errno==EMFILE);
 RPGMRHostDirectory d;assert(!d.capture() && d.error()==EMFILE);for(int f:owned)assert(!close(f));assert(!setrlimit(RLIMIT_NOFILE,&original));assert(!d.restore(true) && d.error()==EMFILE);assert(!d.capture());assert(cwd()==path("host"));dprintf(reportFD,"OBSERVED exhausted_capture_returns_false_EMFILE_no_abort=1\n");
}
static void staleDestructor(bool refused,bool oldExpected) {
 enter("host");int foreign;{RPGMRHostDirectory d;int fd=captureFD(d);enter("A");foreign=replaceWithForeign(fd);if(refused){assert(!d.restore(false) && d.error()==EBUSY);}}
 const bool alive=sameIdentity(foreign,"foreign");
 dprintf(reportFD,"OBSERVED foreign_fd_alive_after_destructor=%d restore_false_used=%d control_old_expected=%d\n",alive?1:0,refused?1:0,oldExpected?1:0);
 assert(alive!=oldExpected);assert(cwd()==path("A"));if(alive)assert(!close(foreign));else assert(errno==EBADF);
}
static void legacyLate() {enter("host");enter("A");RPGMRSessionScope scope;enter("B");scope.restore();assert(cwd()==path("A") && cwd()!=path("host"));dprintf(reportFD,"NEGATIVE legacy_late_baseline_restores_A_not_host=1 no_EngineHost_executed=1\n");}
int main(int argc,char **argv) {
 assert(argc==4);reportFD=fcntl(2,F_DUPFD_CLOEXEC,64);assert(reportFD>=64);assert(!chdir(argv[2]));root=cwd();
 for(const char *name:{"host","A","B","foreign"})assert(!mkdir(path(name).c_str(),0700));
 const std::string name=argv[1];const bool oldExpected=std::string(argv[3])=="old";
 if(name=="early-capture")early();else if(name=="double-capture")doubleCapture();else if(name=="sessions-a-b")sessions();else if(name=="renamed-host")renamed();else if(name=="quiescent-retry")retry();else if(name=="destructor-no-restore")destructorNoRestore();else if(name=="closed-stdin")standardClosed(0);else if(name=="closed-stdout")standardClosed(1);else if(name=="closed-stderr")standardClosed(2);else if(name=="closed-all")standardClosed(-1);else if(name=="closed-backup")closedBackup();else if(name=="stale-backup")staleBackup();else if(name=="fd-exhaustion")fdExhaustion();else if(name=="destructor-stale-unused")staleDestructor(false,oldExpected);else if(name=="destructor-stale-busy")staleDestructor(true,oldExpected);else if(name=="legacy-late-baseline")legacyLate();else return 2;
 dprintf(reportFD,"CASE_COMPLETE %s technical_fixture_only\n",name.c_str());return 0;
}
