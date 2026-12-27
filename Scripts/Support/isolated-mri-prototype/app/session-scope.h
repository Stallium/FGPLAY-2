// Historical negative-control fixture only. ABI3 prepare.py does not copy
// this file and the app patch includes session-image.h instead. Retained for
// the tests demonstrating why global restore and late cwd capture are unsafe.
// Never use this class in a concurrent app or a new session implementation.
#pragma once
#include <vector>
#include <string>
#include <unistd.h>
#include <fcntl.h>
#include <signal.h>
#include <pthread.h>
#include <cstdlib>
#include <cstdio>
extern char **environ;
class RPGMRSessionScope {
    int directory=-1,stdioFD[3],fdFlags[3],statusFlags[3];
    std::vector<std::string> environment;
    struct sigaction actions[NSIG]; bool valid[NSIG]{};
    stack_t stack; sigset_t mask;
public:
    RPGMRSessionScope() {
        directory=open(".",O_RDONLY);if(directory<0)abort();
        for(char **entry=environ;*entry;++entry)environment.emplace_back(*entry);
        for(int fd=0;fd<3;++fd){stdioFD[fd]=dup(fd);fdFlags[fd]=fcntl(fd,F_GETFD);statusFlags[fd]=fcntl(fd,F_GETFL);if(stdioFD[fd]<0)abort();}
        for(int sig=1;sig<NSIG;++sig)valid[sig]=(sig!=SIGKILL && sig!=SIGSTOP && sigaction(sig,nullptr,&actions[sig])==0);
        if(sigaltstack(nullptr,&stack)||pthread_sigmask(SIG_SETMASK,nullptr,&mask))abort();
    }
    void restore() {
        for(int sig=1;sig<NSIG;++sig)if(valid[sig] && sigaction(sig,&actions[sig],nullptr))abort();
        stack_t saved=stack;if((saved.ss_flags&SS_DISABLE)&&saved.ss_size<MINSIGSTKSZ)saved.ss_size=MINSIGSTKSZ;
        if(sigaltstack(&saved,nullptr)||pthread_sigmask(SIG_SETMASK,&mask,nullptr))abort();
        std::vector<std::string> names;for(char **entry=environ;*entry;++entry){std::string s=*entry;names.push_back(s.substr(0,s.find('=')));}
        for(const auto &name:names)if(unsetenv(name.c_str()))abort();
        for(const auto &entry:environment){auto pos=entry.find('=');if(setenv(entry.substr(0,pos).c_str(),entry.c_str()+pos+1,1))abort();}
        if(fchdir(directory))abort();
        fflush(nullptr);
        for(int fd=0;fd<3;++fd){if(dup2(stdioFD[fd],fd)<0||fcntl(fd,F_SETFD,fdFlags[fd])<0||fcntl(fd,F_SETFL,statusFlags[fd])<0)abort();}
        clearerr(stdout);clearerr(stderr);
    }
    ~RPGMRSessionScope(){for(int fd:stdioFD)close(fd);if(directory>=0)close(directory);}
};
bool rpgmrReleaseSessionImage();

struct ScriptBinding;
ScriptBinding *rpgmrBeginSessionImage();
void rpgmrQuarantineSessionAfterNativeFailure();
void rpgmrQuarantineLauncher();
bool rpgmrCanRestoreHostDirectory();
