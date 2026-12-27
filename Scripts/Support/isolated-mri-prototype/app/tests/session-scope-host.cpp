// Disposable process only. Includes the actual app header, no MRI/engine/mock scope.
#include "session-scope.h"
#include <cassert>
#include <cerrno>
#include <cstring>
#include <thread>
#include <sys/stat.h>
#include <sys/resource.h>
#include <limits.h>
#include <string>

static int evidence=-1;
static void baselineHandler(int) {}
static void hostHandler(int) {}
static void runtimeHandler(int) {}
static void install(int sig,void (*fn)(int),int flags=0) {
 struct sigaction a{}; a.sa_handler=fn; a.sa_flags=flags; sigemptyset(&a.sa_mask);
 assert(sigaction(sig,&a,nullptr)==0);
}
static void (*handler(int sig))(int) { struct sigaction a{};assert(!sigaction(sig,nullptr,&a));return a.sa_handler; }
static std::string cwd() { char p[PATH_MAX];assert(getcwd(p,sizeof(p)));return p; }
static bool isValue(const char *key,const char *value) { const char *v=getenv(key);return v && !strcmp(v,value); }
static void envCase() {
 assert(!setenv("RPGMR_SCOPE_HOST_VERSION","old",1));
 assert(!setenv("RPGMR_SCOPE_HOST_REMOVED","present",1));
 assert(!unsetenv("RPGMR_SCOPE_HOST_CREATED"));assert(!unsetenv("RPGMR_SCOPE_RUNTIME_ONLY"));
 RPGMRSessionScope scope;
 assert(!setenv("RPGMR_SCOPE_RUNTIME_ONLY","guest",1));
 assert(!setenv("RPGMR_SCOPE_HOST_VERSION","guest-shared",1));
 // Snapshot and guest writes happen before thread start; join is the explicit
 // barrier before restore. No uncoordinated environ iteration race is fabricated.
 std::thread host([] {
  assert(!setenv("RPGMR_SCOPE_HOST_VERSION","new",1));
  assert(!setenv("RPGMR_SCOPE_HOST_CREATED","created",1));
  assert(!unsetenv("RPGMR_SCOPE_HOST_REMOVED"));
 });host.join();
 assert(isValue("RPGMR_SCOPE_HOST_VERSION","new") && getenv("RPGMR_SCOPE_HOST_CREATED"));
 assert(!getenv("RPGMR_SCOPE_HOST_REMOVED"));scope.restore();
 assert(isValue("RPGMR_SCOPE_HOST_VERSION","old"));assert(!getenv("RPGMR_SCOPE_HOST_CREATED"));
 assert(isValue("RPGMR_SCOPE_HOST_REMOVED","present"));assert(!getenv("RPGMR_SCOPE_RUNTIME_ONLY"));
 dprintf(evidence,"OBSERVED host_replacement_lost=1 host_created_lost=1 host_deletion_lost=1 guest_key_reverted=1\n");
}
static void signalsCase() {
 install(SIGUSR1,baselineHandler);install(SIGUSR2,baselineHandler);
 RPGMRSessionScope scope;install(SIGUSR2,runtimeHandler);
 std::thread host([] { install(SIGUSR1,hostHandler,SA_RESTART); });host.join();
 assert(handler(SIGUSR1)==hostHandler && handler(SIGUSR2)==runtimeHandler);
 scope.restore();assert(handler(SIGUSR1)==baselineHandler && handler(SIGUSR2)==baselineHandler);
 dprintf(evidence,"OBSERVED host_new_handler_lost=1 runtime_handler_reverted=1 no_signal_delivered=1\n");
}
static void touch(const char *path,const char *value) {
 int fd=open(path,O_CREAT|O_TRUNC|O_WRONLY,0600);assert(fd>=0);
 const auto n=strlen(value);assert(write(fd,value,n)==static_cast<ssize_t>(n));assert(!close(fd));
}
static std::string readFile(const char *path) {
 int fd=open(path,O_RDONLY);assert(fd>=0);char b[1024];const auto n=read(fd,b,sizeof(b));assert(n>=0);close(fd);return std::string(b,static_cast<std::size_t>(n));
}
static bool sameFile(int fd,const char *path) { struct stat a{},b{};return !fstat(fd,&a) && !stat(path,&b) && a.st_dev==b.st_dev && a.st_ino==b.st_ino; }
static void stdioCase() {
 assert(freopen("baseline.out","w",stdout));assert(!setvbuf(stdout,nullptr,_IONBF,0));
 RPGMRSessionScope scope;
 assert(freopen("guest.out","w",stdout));assert(!setvbuf(stdout,nullptr,_IONBF,0));
 assert(fputs("guest-before-host\n",stdout)>=0);assert(!fflush(stdout));
 std::thread host([] {
  assert(freopen("host-new.out","w",stdout));assert(!setvbuf(stdout,nullptr,_IONBF,0));
  assert(fputs("host-before-restore\n",stdout)>=0);assert(!fflush(stdout));
 });host.join();assert(sameFile(1,"host-new.out"));
 scope.restore();assert(sameFile(1,"baseline.out"));
 assert(fputs("after-restore\n",stdout)>=0);assert(!fflush(stdout));
 assert(readFile("baseline.out")=="after-restore\n");
 assert(readFile("host-new.out")=="host-before-restore\n");
 assert(readFile("guest.out")=="guest-before-host\n");
 dprintf(evidence,"OBSERVED host_stdout_target_lost=1 post_restore_uses_old_sink=1 existing_output_not_reverted=1\n");
}
static void cwdCase(bool early) {
 assert(!mkdir("host",0700));assert(!mkdir("game",0700));assert(!mkdir("game/inside",0700));
 touch("host/owner.txt","host");touch("game/owner.txt","game");touch("game/inside/owner.txt","inside");
 const std::string root=cwd(),host=root+"/host",game=root+"/game",inside=game+"/inside";
 assert(!chdir(host.c_str()));
 if(early) {
  RPGMRSessionScope scope;assert(!chdir(game.c_str()));assert(!chdir(inside.c_str()));scope.restore();
  assert(cwd()==host && readFile("owner.txt")=="host");
  dprintf(evidence,"CONTROL early_scope_restores_host=1 no_EngineHost_executed=1\n");
 } else {
  // Models observed ordering only: host cwd -> native initialization chdir ->
  // capture. Does not compile or execute EngineHost/config/game code.
  assert(!chdir(game.c_str()));RPGMRSessionScope scope;assert(!chdir(inside.c_str()));
  std::string during;std::thread reader([&] { during=readFile("owner.txt"); });reader.join();
  assert(during=="inside");scope.restore();assert(cwd()==game && cwd()!=host);
  assert(readFile("owner.txt")=="game");
  dprintf(evidence,"OBSERVED late_scope_restores_game=1 host_relative_io_during_scope_sees_guest=1 no_EngineHost_executed=1\n");
 }
}
static void closedBaseline(int selected) {
 if(selected<0) { for(int fd=0;fd<3;++fd)assert(!close(fd)); }
 else assert(!close(selected));
 {
  RPGMRSessionScope scope;scope.restore();
  for(int fd=0;fd<3;++fd)if(selected<0 || fd==selected) {
   struct stat st{};assert(!fstat(fd,&st));assert(S_ISDIR(st.st_mode));
  }
  dprintf(evidence,"OBSERVED closed_baseline_constructor_did_not_abort=1 restore_temporarily_opened_directory=1 selected=%d\n",selected);
 }
 for(int fd=0;fd<3;++fd)if(selected<0 || fd==selected) {
  errno=0;assert(fcntl(fd,F_GETFD)==-1 && errno==EBADF);
 }
 dprintf(evidence,"OBSERVED destructor_recloses_originally_closed_descriptor=1\n");
}
static void closedBackupAbort() {
 assert(freopen("abort-baseline.out","w",stdout));assert(!setvbuf(stdout,nullptr,_IONBF,0));
 bool before[128]{};for(int fd=0;fd<128;++fd)before[fd]=fcntl(fd,F_GETFD)>=0;
 RPGMRSessionScope scope;int backup=-1,count=0;
 for(int fd=3;fd<128;++fd)if(!before[fd] && fcntl(fd,F_GETFD)>=0 && sameFile(fd,"abort-baseline.out")) { backup=fd;++count; }
 assert(count==1 && backup>=3);assert(!close(backup));
 dprintf(evidence,"EXPECT_ABORT closed_stdout_backup_fd=%d errno_expected=EBADF no_private_member_access=1\n",backup);
 scope.restore();dprintf(evidence,"UNEXPECTED restore returned\n");_exit(99);
}
int main(int argc,char **argv) {
 assert(argc==3);evidence=fcntl(STDERR_FILENO,F_DUPFD_CLOEXEC,32);assert(evidence>=32);
 // Only this disposable process: prevent core files for the expected SIGABRT.
 struct rlimit limit{0,0};assert(!setrlimit(RLIMIT_CORE,&limit));
 assert(!chdir(argv[2]));
 const std::string name=argv[1];
 if(name=="env-host-write")envCase();
 else if(name=="signal-host-handler")signalsCase();
 else if(name=="stdio-host-reopen")stdioCase();
 else if(name=="cwd-late-snapshot")cwdCase(false);
 else if(name=="cwd-early-control")cwdCase(true);
 else if(name=="closed-baseline-stdin")closedBaseline(0);
 else if(name=="closed-baseline-stdout")closedBaseline(1);
 else if(name=="closed-baseline-stderr")closedBaseline(2);
 else if(name=="closed-baseline-all")closedBaseline(-1);
 else if(name=="closed-backup-abort")closedBackupAbort();
 else return 2;
 dprintf(evidence,"CASE_COMPLETE %s expected_baseline_behavior_reproduced\n",name.c_str());return 0;
}
