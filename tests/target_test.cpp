// SPDX-License-Identifier: GPL-2.0-or-later
#include "../ProtocolChecks.hpp"
#include "../RtlFwParse.h"
#include <assert.h>
#include <vector>
#include <fstream>
#include <stdio.h>
#include <iterator>
int main() {
    uint8_t complete[]={0x0e,5,1,0x20,0xfc,0,0x80};
    assert(rtlEventOutcome(complete,sizeof complete,0xfc20)==RTL_EVENT_COMPLETE);
    assert(rtlEventOutcome(complete,6,0xfc20)==RTL_EVENT_MALFORMED);
    assert(rtlEventOutcome(complete,sizeof complete,0xfc61)==RTL_EVENT_IGNORE);
    complete[5]=1;
    assert(rtlEventOutcome(complete,sizeof complete,0xfc20)==RTL_EVENT_REJECTED);
    uint8_t pending[]={0x0f,4,0,1,0x20,0xfc};
    assert(rtlEventOutcome(pending,sizeof pending,0xfc20)==RTL_EVENT_ACCEPTED);
    pending[2]=0x12;
    assert(rtlEventOutcome(pending,sizeof pending,0xfc20)==RTL_EVENT_REJECTED);
    assert(rtlEventOutcome(nullptr,0,0xfc20)==RTL_EVENT_MALFORMED);
    std::ifstream in("firmware/rtl8852au_fw.bin",std::ios::binary);
    std::vector<uint8_t> b((std::istreambuf_iterator<char>(in)),{}), out(b.size());
    assert(b.size()==63352 && rtlFindProjectId(b.data(),b.size())==18);
    RtlSubsecRef refs[512];
    uint32_t n=rtlParseFirmwareV2(b.data(),b.size(),1,0,refs,512,out.data(),out.size());
    assert(n==63293);
    std::ofstream("tests/payload.bin",std::ios::binary).write((char*)out.data(),n);
    assert(rtlParseFirmwareV2(b.data(),b.size(),0,0,refs,512,out.data(),out.size())==0);
    assert(rtlParseFirmwareV2(b.data(),b.size(),1,0,refs,0,out.data(),out.size())==0);
    uint8_t sentinel=0xA5;
    assert(rtlParseFirmwareV2(b.data(),b.size(),1,0,refs,512,&sentinel,1)==63293);
    assert(sentinel==0xA5);
    assert(rtlParseFirmwareV2(b.data(),b.size(),255,0,refs,512,out.data(),out.size())==0);
    for(size_t len=0;len<b.size();len++)
        assert(rtlParseFirmwareV2(b.data(),len,1,0,refs,512,out.data(),out.size())==0);
    auto bad=b;bad[24]=0xff;bad[25]=bad[26]=bad[27]=0xff;
    assert(rtlParseFirmwareV2(bad.data(),bad.size(),1,0,refs,512,out.data(),out.size())==0);
    // A malformed later subsection must reject the entire image, not upload
    // just the first valid part. Same-ECO snippets are ordered by priority.
    auto synthetic=std::vector<uint8_t>(20,0);
    memcpy(synthetic.data(),"RTBTCore",8);synthetic[16]=1;
    const uint8_t sections[]={1,0,0,0,26,0,0,0,2,0,0,0,
      2,20,0,0,3,0,0,0,'A','A','A',2,10,0,0,3,0,0,0,'B','B','B',
      0xff,0x12,1,0,0x51,4,0xfd,0x77};
    synthetic.insert(synthetic.end(),sections,sections+sizeof sections);
    assert(rtlParseFirmwareV2(synthetic.data(),synthetic.size(),1,0,refs,512,out.data(),out.size())==6);
    assert(memcmp(out.data(),"BBBAAA",6)==0);
    assert(rtlParseFirmwareV2(synthetic.data(),synthetic.size(),1,0,refs,1,out.data(),out.size())==0);
    synthetic[47]=0xff;
    assert(rtlParseFirmwareV2(synthetic.data(),synthetic.size(),1,0,refs,512,out.data(),out.size())==0);
    uint8_t index=0;uint32_t offset=0,length=0;
    assert(rtlFragmentPlan(252,0,&index,&offset,&length) && index==0 && length==252);
    assert(rtlFragmentPlan(252,1,&index,&offset,&length) && index==0x81 && offset==252 && length==0);
    assert(rtlFragmentPlan(63293,127,&index,&offset,&length) && index==127);
    assert(rtlFragmentPlan(63293,128,&index,&offset,&length) && index==1);
    assert(rtlFragmentPlan(63293,251,&index,&offset,&length) && index==0xfc && length==41);
    assert(!rtlFragmentPlan(63293,252,&index,&offset,&length));
    assert(!rtlFragmentPlan(0,0,&index,&offset,&length));
    complete[5]=0;complete[6]=0xfc;
    assert(rtlDownloadAckValid(complete,sizeof complete,0xfc));
    assert(!rtlDownloadAckValid(complete,sizeof complete,0xfb));
    assert(!rtlDownloadAckValid(complete,6,0xfc));
    puts("PASS: target v2 payload, malformed containers, HCI status/completion validation");
}
