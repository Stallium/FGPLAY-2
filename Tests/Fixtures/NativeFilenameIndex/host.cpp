#include "filename_index.h"
#include <cassert>
#include <cstring>
#include <random>
#include <iostream>
#include <chrono>
#include <array>
static size_t comparisons=0, handlerChecks=0;
std::vector<size_t> original(const std::vector<std::string>& names,const std::string& requested) {
 std::vector<size_t> out;
 for(size_t i=0;i<names.size();++i){const char* filename=names[i].c_str();if(std::strncmp(filename,requested.c_str(),requested.size())!=0)continue;char last=filename[requested.size()];if(last!='.'&&last!='\0')continue;out.push_back(i);}return out;
}
struct Outcome {std::vector<size_t> visited;size_t matchCount=0;bool error=false;bool accepted=false;bool operator==(const Outcome&o)const{return visited==o.visited&&matchCount==o.matchCount&&error==o.error&&accepted==o.accepted;}};
Outcome handler(const std::vector<size_t>& candidates,size_t accept,size_t fail){Outcome o;for(size_t i:candidates){o.visited.push_back(i);if(i==fail){o.error=true;break;}++o.matchCount;if(i==accept){o.accepted=true;break;}}return o;}
void compare(const std::vector<std::string>&names,const FilenameIndex&index,const std::string&key) {
 auto old=original(names,key),now=index.matches(names,key);assert(old==now);++comparisons;
 // All-reject, accept first/last/middle, and physical read failure before/after a rejection.
 for(auto pair:std::array<std::pair<size_t,size_t>,7>{{{SIZE_MAX,SIZE_MAX},{old.empty()?SIZE_MAX:old.front(),SIZE_MAX},{old.empty()?SIZE_MAX:old.back(),SIZE_MAX},{old.empty()?SIZE_MAX:old[old.size()/2],SIZE_MAX},{SIZE_MAX,old.empty()?SIZE_MAX:old.front()},{SIZE_MAX,old.empty()?SIZE_MAX:old.back()},{old.empty()?SIZE_MAX:old.back(),old.empty()?SIZE_MAX:old.front()}}}){assert(handler(old,pair.first,pair.second)==handler(now,pair.first,pair.second));++handlerChecks;}
}
std::string randomName(std::mt19937_64&r){const std::vector<std::string> parts={"a","b","c","0","9","_","-",".","añil","pokémon","é","界","πα"};std::string out;for(size_t i=0,n=r()%7;i<n;++i)out+=parts[r()%parts.size()];const std::array<std::string,7> exts={"",".png",".jpg",".ogg",".png.old","..dat",".rxdata"};return out+exts[r()%exts.size()];}
int main(int argc,char**argv){std::mt19937_64 rng(0x51F1E20261005ULL);FilenameIndex index;std::vector<std::string> empty;compare(empty,index,"");compare(empty,index,"missing");index.build(empty);compare(empty,index,".png");
 const std::vector<std::string> edge={"sprite.jpg","sprite.png","sprite","sprite.png.old","sprite2.png","sprite.","sprite..png","",".png",".hidden","pokémon.png","pokémon.jpg","pokémonx.png","ñ.png","ñ.png","sprite.PNG"};index.build(edge);for(auto key:{"sprite","sprite.png","sprite.jpg","sprite.","",".","pokémon","ñ","missing","sprite2","sprite.PNG"})compare(edge,index,key);
 for(size_t iteration=0;iteration<140;++iteration){std::vector<std::string> names;for(size_t i=0,n=rng()%750;i<n;++i)names.push_back(randomName(rng));index.build(names);for(size_t q=0;q<180;++q){std::string key=q%3==0||names.empty()?randomName(rng):names[rng()%names.size()];if(q%4==0){auto dot=key.rfind('.');if(dot!=std::string::npos)key.resize(dot);}compare(names,index,key);}}
 index.build(edge);compare(edge,index,"sprite");index.build(empty);compare(empty,index,"sprite");std::vector<std::string> reordered(edge.rbegin(),edge.rend());index.build(reordered);compare(reordered,index,"sprite");
 std::cout<<"{\"status\":\"PASS\",\"candidateComparisons\":"<<comparisons<<",\"handlerOutcomeChecks\":"<<handlerChecks<<",\"seed\":\"0x51F1E20261005\"";
 if(argc>1&&std::string(argv[1])=="--benchmark") {std::vector<std::string> names;for(size_t i=0;i<20000;++i)names.push_back("sprite_"+std::to_string(i)+".png");std::shuffle(names.begin(),names.end(),rng);std::vector<std::string> queries;for(size_t i=0;i<5000;++i)queries.push_back(i%5==0?"missing_"+std::to_string(i):"sprite_"+std::to_string(rng()%20000));using Clock=std::chrono::steady_clock;auto start=Clock::now();index.build(names);auto end=Clock::now();double build=std::chrono::duration<double,std::milli>(end-start).count();volatile size_t sink=0;std::cout<<",\"benchmark\":{\"files\":20000,\"queries\":5000,\"buildMS\":"<<build<<",\"passes\":[";for(int pass=0;pass<3;++pass){start=Clock::now();for(auto&key:queries)sink+=original(names,key).size();end=Clock::now();double old=std::chrono::duration<double,std::milli>(end-start).count();start=Clock::now();for(auto&key:queries)sink+=index.matches(names,key).size();end=Clock::now();double now=std::chrono::duration<double,std::milli>(end-start).count();if(pass)std::cout<<",";std::cout<<"{\"linearMS\":"<<old<<",\"indexMS\":"<<now<<"}";}std::cout<<"],\"sink\":"<<sink<<"}";}
 std::cout<<"}\n";}
