#include "session-streams.h"
#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <mutex>
#include <signal.h>
#include <string>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>
static int report=-1;
#define CHECK(x) do{if(!(x)){dprintf(report,"FAIL line=%d errno=%d %s\n",__LINE__,errno,#x);_exit(1);}}while(0)
static std::mutex sinkMutex;static std::string outBytes,errBytes;static unsigned callbacks;
static void sink(int tag,const char *p,size_t size){std::lock_guard<std::mutex> lock(sinkMutex);CHECK(tag==1 || tag==2);(tag==1?outBytes:errBytes).append(p,size);callbacks++;}
static void writeAll(int fd,const std::string &s){size_t offset=0;while(offset<s.size()){ssize_t n=write(fd,s.data()+offset,s.size()-offset);if(n<0 && errno==EINTR)continue;CHECK(n>0);offset+=n;}}
static std::vector<int> fds(){std::vector<int> v;for(int i=0;i<512;i++)if(fcntl(i,F_GETFD)>=0)v.push_back(i);return v;}
struct Handle{dev_t dev;ino_t ino;mode_t mode;int descriptorFlags,statusFlags;off_t offset;std::string bytes;};
static Handle state(int fd){struct stat s{};CHECK(!fstat(fd,&s));char bytes[128];ssize_t n=pread(fd,bytes,sizeof(bytes),0);CHECK(n>=0);return{s.st_dev,s.st_ino,s.st_mode,fcntl(fd,F_GETFD),fcntl(fd,F_GETFL),lseek(fd,0,SEEK_CUR),std::string(bytes,n)};}
static void same(int fd,const Handle &a){auto b=state(fd);CHECK(a.dev==b.dev && a.ino==b.ino && a.mode==b.mode && a.descriptorFlags==b.descriptorFlags && a.statusFlags==b.statusFlags && a.offset==b.offset && a.bytes==b.bytes);}
static void warmup(){std::thread t([]{});t.join();}
static void sandbox(const std::string &dir){for(int i=0;i<3;i++){std::string path=dir+"/host"+std::to_string(i);int fd=open(path.c_str(),O_CREAT|O_EXCL|O_RDWR|O_CLOEXEC,0600);CHECK(fd>=3);writeAll(fd,"HOST-FILE-"+std::to_string(i));CHECK(dup2(fd,i)==i);CHECK(!close(fd));CHECK(lseek(i,2,SEEK_SET)==2);CHECK(!fcntl(i,F_SETFL,O_NONBLOCK|(i?O_APPEND:0)));}}
struct Signals{struct sigaction slots[NSIG];sigset_t mask;stack_t stack;};
static Signals signalState(){Signals s{};for(int i=1;i<NSIG;i++)if(i!=SIGKILL && i!=SIGSTOP)CHECK(!sigaction(i,nullptr,&s.slots[i]));CHECK(!pthread_sigmask(SIG_SETMASK,nullptr,&s.mask));CHECK(!sigaltstack(nullptr,&s.stack));return s;}
static void sameSignals(const Signals &s){auto n=signalState();for(int i=1;i<NSIG;i++){CHECK(sigismember(&s.mask,i)==sigismember(&n.mask,i));if(i==SIGKILL || i==SIGSTOP)continue;CHECK(s.slots[i].sa_handler==n.slots[i].sa_handler && s.slots[i].sa_flags==n.slots[i].sa_flags);for(int j=1;j<NSIG;j++)CHECK(sigismember(&s.slots[i].sa_mask,j)==sigismember(&n.slots[i].sa_mask,j));}CHECK(s.stack.ss_sp==n.stack.ss_sp && s.stack.ss_size==n.stack.ss_size && s.stack.ss_flags==n.stack.ss_flags);}
static void ownDescriptors(RPGMRSessionStreams &s,int *copy){for(int i=0;i<3;i++){copy[i]=s.descriptors()[i];CHECK(copy[i]>=3 && (fcntl(copy[i],F_GETFD)&FD_CLOEXEC));}char b;CHECK(read(copy[0],&b,1)==0);}
static void noLaterCallbacks(unsigned before){std::this_thread::sleep_for(std::chrono::milliseconds(20));CHECK(callbacks==before);}
static void closeCopies(int *copy){for(int i=0;i<3;i++){CHECK(!close(copy[i]));copy[i]=-1;}}
static void tags(bool destructorOnly){unsigned done;{RPGMRSessionStreams s;CHECK(s.open(sink));int copy[3];ownDescriptors(s,copy);writeAll(copy[1],"OUT-tag\n");writeAll(copy[2],"ERR-tag\n");if(!destructorOnly){s.finish();done=callbacks;s.finish();CHECK(callbacks==done);for(int fd:copy)CHECK(fcntl(fd,F_GETFD)==-1 && errno==EBADF);} }CHECK(outBytes=="OUT-tag\n" && errBytes=="ERR-tag\n");noLaterCallbacks(callbacks);}
static void reuseTransferred(){int foreign[3];{RPGMRSessionStreams s;CHECK(s.open(sink));int copy[3];ownDescriptors(s,copy);s.transfer();for(int fd:s.descriptors()?std::vector<int>(s.descriptors(),s.descriptors()+3):std::vector<int>{})CHECK(fd==-1);for(int i=0;i<3;i++){int number=copy[i];CHECK(!close(number));int fd=open("/dev/null",O_RDONLY|O_CLOEXEC);CHECK(fd>=3);if(fd!=number){CHECK(dup2(fd,number)==number);CHECK(!close(fd));}foreign[i]=number;}s.finish();for(int fd:foreign)CHECK(fcntl(fd,F_GETFD)>=0);}for(int fd:foreign){CHECK(fcntl(fd,F_GETFD)>=0);CHECK(!close(fd));}CHECK(callbacks==0);}
static void spam(){RPGMRSessionStreams s;CHECK(s.open(sink));int copy[3];ownDescriptors(s,copy);writeAll(copy[1],std::string(3*1024*1024,'A'));writeAll(copy[2],std::string(8192,'B'));s.finish();CHECK(outBytes==std::string(2*1024*1024,'A'));CHECK(errBytes=="ruby_stdio_truncated limit_bytes=2097152");noLaterCallbacks(callbacks);}
static void idle(){RPGMRSessionStreams s;CHECK(s.open(sink));int copy[3];ownDescriptors(s,copy);s.transfer();auto start=std::chrono::steady_clock::now();s.finish();auto ms=std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now()-start).count();CHECK(ms<2000 && !callbacks);dprintf(report,"OBSERVED idle_join_ms=%lld bound_assert_ms=2000 poll_source_ms=16\n",static_cast<long long>(ms));closeCopies(copy);}
static void lastBurst(){RPGMRSessionStreams s;CHECK(s.open(sink));int copy[3];ownDescriptors(s,copy);s.transfer();CHECK(!fcntl(copy[1],F_SETFL,O_NONBLOCK));char bytes[4096];memset(bytes,'L',sizeof(bytes));for(int i=0;i<8;i++){ssize_t n=write(copy[1],bytes,sizeof(bytes));if(n<0){CHECK(errno==EAGAIN);break;}}s.finish();unsigned n=callbacks;noLaterCallbacks(n);CHECK(outBytes.find_first_not_of('L')==std::string::npos);closeCopies(copy);dprintf(report,"OBSERVED leaked_writer_control bounded_finish=1 no_full_drain_claim=1 bytes=%zu\n",outBytes.size());}
static void exhaustion(){struct rlimit original{};CHECK(!getrlimit(RLIMIT_NOFILE,&original));auto limit=original;limit.rlim_cur=std::min<rlim_t>(original.rlim_cur,96);CHECK(!setrlimit(RLIMIT_NOFILE,&limit));std::vector<int> owned;int fd;while((fd=open("/dev/null",O_RDONLY|O_CLOEXEC))>=0)owned.push_back(fd);CHECK(errno==EMFILE);{RPGMRSessionStreams s;CHECK(!s.open(sink) && s.error()==EMFILE);CHECK(!s.open(sink) && s.error()==EALREADY);s.finish();}for(int f:owned)CHECK(!close(f));CHECK(!setrlimit(RLIMIT_NOFILE,&original));CHECK(!callbacks);}
static void doubleOpen(){RPGMRSessionStreams s;CHECK(s.open(sink));int copy[3];ownDescriptors(s,copy);CHECK(!s.open(sink) && s.error()==EALREADY);writeAll(copy[1],"alive");s.finish();CHECK(outBytes=="alive" && errBytes.empty());}
static void nullSink(){RPGMRSessionStreams s;CHECK(s.open(nullptr));int copy[3];ownDescriptors(s,copy);writeAll(copy[1],std::string(256*1024,'N'));s.finish();CHECK(!callbacks);}
int main(int argc,char **argv){CHECK(argc==3);report=fcntl(1,F_DUPFD_CLOEXEC,64);CHECK(report>=64);warmup();sandbox(argv[2]);std::string name=argv[1];bool closed=name=="closed-standard";Handle host[3];if(!closed)for(int i=0;i<3;i++)host[i]=state(i);
 std::string path=std::string(argv[2])+"/foreign";int foreign=open(path.c_str(),O_CREAT|O_EXCL|O_RDWR|O_CLOEXEC,0600);CHECK(foreign>=3);writeAll(foreign,"FOREIGN");CHECK(lseek(foreign,1,SEEK_SET)==1);auto foreignState=state(foreign);if(closed)for(int i=0;i<3;i++)CHECK(!close(i));auto baseline=fds();auto signals=signalState();
 if(name=="eof-tags" || name=="closed-standard")tags(false);else if(name=="pretransfer-destructor")tags(true);else if(name=="transfer-reuse")reuseTransferred();else if(name=="spam-budget")spam();else if(name=="idle-finish")idle();else if(name=="bounded-last-burst")lastBurst();else if(name=="descriptor-exhaustion")exhaustion();else if(name=="double-open")doubleOpen();else if(name=="null-sink")nullSink();else CHECK(false);
 CHECK(fds()==baseline);sameSignals(signals);same(foreign,foreignState);CHECK(!close(foreign));if(closed){for(int i=0;i<3;i++)CHECK(fcntl(i,F_GETFD)==-1 && errno==EBADF);}else for(int i=0;i<3;i++)same(i,host[i]);noLaterCallbacks(callbacks);
 dprintf(report,"PASS %s FD/kernel/mask/altstack/host0-2/foreign preserved callbacks=%u\n",name.c_str(),callbacks);return 0;
}
