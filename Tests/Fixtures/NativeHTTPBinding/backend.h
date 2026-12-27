#pragma once
#include <ruby.h>
#include <ruby/thread.h>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include "exception.h"
extern "C" int ruby_thread_has_gvl_p(void);
namespace fixture {
static std::atomic<int> requests{0},responses{0},nativeCalls{0},rubyCalls{0},transactions{0};
static std::mutex mutex;
static std::condition_variable cv;
static bool block=false,entered=false,released=false;
static std::string error,path,body,ctype;
static std::unordered_map<std::string,std::string> headers,postData;
inline void rubyGVL(){ if(!ruby_thread_has_gvl_p()) {
#ifdef HTTP_FIXTURE_NEGATIVE
 std::fputs("EXPECTED_FAILURE Ruby response API requires GVL\n",stderr);std::_Exit(86);
#else
 std::abort();
#endif
 } ++rubyCalls; if((error=="ruby_response" && rubyCalls==1)||(error=="ruby_response_body" && rubyCalls==3)||(error=="ruby_response_header" && rubyCalls==7)) rb_raise(rb_eRuntimeError,"fake Ruby response failure"); }
inline void execute(const std::string &p,const std::string &b,const std::string &c,
                    const std::unordered_map<std::string,std::string> &h,
                    const std::unordered_map<std::string,std::string> &d) {
 if(ruby_thread_has_gvl_p()) std::abort();
 ++nativeCalls; std::unique_lock<std::mutex> lock(mutex); entered=true;cv.notify_all();
 if(block && !cv.wait_for(lock,std::chrono::seconds(5),[]{return released;})) throw std::runtime_error("fixture deadline");
 path=p;body=b;ctype=c;headers=h;postData=d;
 if(error=="engine") throw Exception(Exception::MKXPError,"fake engine failure");
 if(error=="std") throw std::runtime_error("fake std failure");
 if(error=="unknown") throw 41;
 if(error=="bad_alloc") throw std::bad_alloc();
 }
}
namespace mkxp_net {
using StringMap=std::unordered_map<std::string,std::string>;
class HTTPResponse {
 std::string body_="response-text";
 StringMap headers_{{"Content-Type","text/plain"},{"X-Fake","yes"}};
public:
 HTTPResponse(){++fixture::responses;}
 HTTPResponse(const HTTPResponse &o):body_(o.body_),headers_(o.headers_){++fixture::responses;}
 HTTPResponse(HTTPResponse &&o):body_(std::move(o.body_)),headers_(std::move(o.headers_)){++fixture::responses;}
 ~HTTPResponse(){--fixture::responses;}
 int status(){return 201;}
 std::string &body(){return body_;}
 StringMap &headers(){return headers_;}
};
class HTTPRequest {
 StringMap headers_;
public:
 std::string destination;
 explicit HTTPRequest(const char *p,bool=true):destination(p){++fixture::requests;}
 ~HTTPRequest(){--fixture::requests;}
 StringMap &headers(){return headers_;}
 HTTPResponse get(){fixture::execute(destination,"","",headers_,{});return HTTPResponse();}
 HTTPResponse post(StringMap &d){fixture::execute(destination,"","",headers_,d);return HTTPResponse();}
 HTTPResponse post(const std::string &b,const char *c){fixture::execute(destination,b,c,headers_,{});return HTTPResponse();}
};
}
