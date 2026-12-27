#include "rapidcsv.h"
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <sstream>
#include <string>
#include <vector>
#define CHECK(x) do{if(!(x)){std::cerr<<"FAIL line="<<__LINE__<<" "<<#x<<"\n";std::exit(1);}}while(0)
static void writeBytes(const std::string &path,const std::string &s){std::ofstream f(path,std::ios::binary);CHECK(f);f.write(s.data(),s.size());CHECK(f.good());}
static std::string readBytes(const std::string &path){std::ifstream f(path,std::ios::binary);CHECK(f);return std::string(std::istreambuf_iterator<char>(f),{});}
struct Example{std::string name,input,fileExport,streamExport;bool labels;};
int main(int argc,char **argv){CHECK(argc==2);const std::string root=argv[1];const std::string bom("\xef\xbb\xbf",3);
 const std::string body="id,text,name\n1,\"a,b\",\"áñ 日本\"\n2,\"say \"\"hi\"\",x\",é\n";
 std::vector<Example> cases={{"no-bom",body,body,body,true},{"utf8-bom",bom+body,bom+body,body,true},{"zero-bytes","","","",false},{"one-byte","x","x\n","x\n",false},{"two-bytes","xy","xy\n","xy\n",false},{"partial-bom-one",bom.substr(0,1),bom.substr(0,1)+"\n",bom.substr(0,1)+"\n",false},{"partial-bom-two",bom.substr(0,2),bom.substr(0,2)+"\n",bom.substr(0,2)+"\n",false},{"bom-only",bom,bom,"",false}};
 for(const auto &c:cases){auto path=root+"/"+c.name+".csv";writeBytes(path,c.input);rapidcsv::LabelParams labels(c.labels?0:-1,-1);rapidcsv::Document doc(path,labels);
  if(c.labels){CHECK(doc.GetRowCount()==2 && doc.GetColumnCount()==3);CHECK(doc.GetColumnName(0)=="id" && doc.GetColumnName(1)=="text" && doc.GetColumnName(2)=="name");CHECK(doc.GetCell<std::string>(1,0)=="a,b");CHECK(doc.GetCell<std::string>(2,0)=="áñ 日本");CHECK(doc.GetCell<std::string>(1,1)=="say \"hi\",x");CHECK(doc.GetCell<std::string>(2,1)=="é");}
  else{bool empty=c.input.empty() || c.name=="bom-only";CHECK(doc.GetRowCount()==(empty?0:1));if(!empty){CHECK(doc.GetColumnCount()==1);CHECK(doc.GetCell<std::string>(0,0)==c.input);}}
  auto saved=root+"/"+c.name+".saved.csv";doc.Save(saved);CHECK(readBytes(saved)==c.fileExport);CHECK(readBytes(path)==c.input);
  rapidcsv::Document reread(saved,labels);CHECK(reread.GetRowCount()==doc.GetRowCount());if(c.labels)CHECK(reread.GetCell<std::string>(2,0)=="áñ 日本");
  std::ostringstream exported;doc.Save(exported);CHECK(exported.str()==c.streamExport);writeBytes(root+"/"+c.name+".stream.csv",exported.str());
  std::istringstream input(c.input);rapidcsv::Document streamDoc(input,labels);std::ostringstream streamSaved;streamDoc.Save(streamSaved);CHECK(streamSaved.str()==c.streamExport);CHECK(streamDoc.GetRowCount()==doc.GetRowCount());
  std::cout<<"PASS "<<c.name<<"\n";
 }
 return 0;
}
