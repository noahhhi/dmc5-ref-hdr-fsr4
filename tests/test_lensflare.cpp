// Offline tests; requires locally extracted, exact-match game VS fixtures.
#include "LensFlareShaderPatch.hpp"
#include <cassert>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <limits>
namespace lf=hdr_curve::lensflare;
int main(int argc,char**argv) {
 assert(argc==3);std::ifstream input(argv[1],std::ios::binary);
 std::vector<uint8_t> original{std::istreambuf_iterator<char>(input),{}};
 assert(lf::target(original.data(),original.size())>=0);
 std::filesystem::create_directories(argv[2]);
 for(unsigned phase=0;phase<8;++phase) {
  const auto xy=lf::phase(phase);assert(lf::match(xy[0],xy[1])==int(phase));
  auto bytes=lf::patch(original.data(),original.size(),phase);
  assert(bytes.size()==original.size()+17*127*4+8);
  assert(lf::read(bytes.data()+24)==bytes.size());
  std::array<uint8_t,16> hash{};hdr_curve::dxbc_hash::ComputeHashRetail(bytes.data()+20,uint32_t(bytes.size()-20),hash.data());
  assert(!memcmp(bytes.data()+4,hash.data(),16));
  unsigned samples=0,count16=0,temps=0,screen=0;
  for(unsigned section=0;section<lf::read(bytes.data()+28);++section) {
   const auto offset=lf::read(bytes.data()+32+section*4);assert(offset+8<=bytes.size());
   const auto size=lf::read(bytes.data()+offset+4);assert(offset+8+size<=bytes.size());
   if(memcmp(bytes.data()+offset,"SHEX",4)&&memcmp(bytes.data()+offset,"SHDR",4))continue;
   std::vector<uint32_t>w(size/4);memcpy(w.data(),bytes.data()+offset+8,size);assert(w[1]==w.size());
   for(size_t at=2;at<w.size();) {
    const auto op=w[at]&0x7ff;unsigned len=(w[at]>>24)&0x7f;if(op==53)len=w[at+1];assert(len&&at+len<=w.size());
    if(op==71)++samples;
    assert(op!=84);
    if(op==104){assert(w[at+1]==11);++temps;}
    if(op==89&&len==4&&w[at+2]==0){assert(w[at+3]==24);++screen;}
    const std::array<uint32_t,10> forced{0x0a000037,0x00100012,2,0x0020800a,2,2,0x00004001,16,0x00004001,0};
    if(len==10&&std::equal(forced.begin(),forced.end(),w.begin()+at)) {
     ++count16;for(uint32_t count:{0u,1u,4u,16u,100u})assert((count?forced[7]:forced[9])==(count?16u:0u));
    }
    at+=len;
   }
  }
  assert(samples==68&&count16==1&&temps==1&&screen==1);
  std::ofstream out(std::filesystem::path(argv[2])/(std::to_string(phase)+".dxbc"),std::ios::binary);out.write((char*)bytes.data(),bytes.size());
 }
 assert(lf::patch(original.data(),original.size(),8).empty());
 auto bad=original;bad[40]^=1;assert(lf::patch(bad.data(),bad.size(),0).empty());
 assert(lf::patch(nullptr,0,0).empty());assert(lf::match(0,0)==-1);
 assert(lf::match(std::numeric_limits<float>::quiet_NaN(),0)==-1);
 assert(lf::compatible(1280,800,1280,800,1280,800,2,-2));
 assert(lf::compatible(1920,1080,1920,1080,1920,1080,2,-2));
 assert(!lf::compatible(1280,800,1279,800,1280,800,2,-2));
 assert(!lf::compatible(1280,800,1280,799,1280,800,2,-2));
 assert(!lf::compatible(960,600,960,600,1280,800,2,-2));
 assert(!lf::compatible(0,0,0,0,0,0,2,-2));
 assert(!lf::compatible(1280,800,1280,800,1280,800,1,-2));
 assert(!lf::compatible(1280,800,1280,800,1280,800,2,2));
 std::cout<<"PASS: 8 phases, CRC allowlist, checksum, 68 comparisons, count-zero preserved, bounds, grid/scale fallback\n";
}
