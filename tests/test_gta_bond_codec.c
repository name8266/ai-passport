#include "bond_codec.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static vg_bond_record_t record(uint8_t kind, uint8_t peer)
{
    vg_bond_record_t r = {.kind=kind, .addr_type=1, .addr={1,2,3,4,5,peer},
        .key_size=16, .flags=VG_BOND_LTK|VG_BOND_IRK|VG_BOND_SC, .ediv=0x1234,
        .bond_count=42, .rand_num=UINT64_C(0x1020304050607080), .sign_counter=12345};
    memset(r.ltk, 0x34, sizeof(r.ltk));
    memset(r.irk, 0x56, sizeof(r.irk));
    memset(r.csrk, 0x78, sizeof(r.csrk)); /* Must be omitted when not present. */
    return r;
}

static void reconciliation(void)
{
    vg_bond_record_t old[2] = {record(VG_BOND_OUR,3), record(VG_BOND_PEER,3)};
    for (unsigned i=0;i<2;++i) { old[i].ediv=0; old[i].rand_num=0; }
    vg_bond_record_t observed[2] = {old[0],old[1]};
    vg_bond_record_t next[VG_BOND_MAX_RECORDS];
    vg_bond_change_t change = {.addr_type=1,.addr={1,2,3,4,5,3}};
    size_t n=0;
    assert(vg_bond_is_coherent(old,2));
    assert(!vg_bond_is_coherent(old,1));
    change.flags=VG_BOND_WRITTEN_OUR;
    observed[0].ltk[1]^=1;
    assert(vg_bond_reconcile(old,2,observed,1,&change,1,next,6,&n) && n==2);
    assert(next[0].ltk[1]==old[0].ltk[1]); /* Failed partial update doesn't erase it. */
    assert(vg_bond_reconcile(old,2,observed,2,&change,1,next,6,&n) && n==2);
    assert(next[0].ltk[1]==old[0].ltk[1]);
    change.flags=VG_BOND_WRITTEN_OUR|VG_BOND_WRITTEN_PEER;
    assert(!vg_bond_is_coherent(observed,2));
    assert(vg_bond_reconcile(old,2,observed,2,&change,1,next,6,&n) && n==2);
    assert(next[0].ltk[1]==old[0].ltk[1]); /* Even two SC writes cannot store unequal LTKs. */
    observed[1].ltk[1]=observed[0].ltk[1];
    assert(vg_bond_reconcile(old,2,observed,2,&change,1,next,6,&n) && n==2);
    assert(next[0].ltk[1]==observed[0].ltk[1]); /* Healthy new generation. */
    change.flags=VG_BOND_DELETED;
    assert(vg_bond_reconcile(old,2,old,2,&change,1,next,6,&n) && n==0);
    assert(vg_bond_reconcile(old,2,observed,1,&change,1,next,6,&n) && n==0);
    vg_bond_record_t two[4] = {old[0],old[1],old[0],old[1]};
    two[2].addr[5]=4; two[3].addr[5]=4;
    assert(vg_bond_reconcile(two,4,two,4,&change,1,next,6,&n) && n==2);
    assert(next[0].addr[5]==4 && next[1].addr[5]==4); /* Only selected identity deleted. */
    change.flags|=VG_BOND_WRITTEN_OUR|VG_BOND_WRITTEN_PEER;
    assert(vg_bond_reconcile(old,2,observed,2,&change,1,next,6,&n) && n==2); /* Explicit new pair. */
    old[0].flags &= (uint8_t)~VG_BOND_SC; old[1].flags &= (uint8_t)~VG_BOND_SC;
    old[1].ltk[0]^=1; /* Different directional legacy keys are legitimate. */
    assert(vg_bond_is_coherent(old,2));
    observed[0]=old[0]; observed[1]=old[1]; observed[0].ltk[1]^=1;
    change.flags=VG_BOND_WRITTEN_OUR;
    assert(vg_bond_reconcile(old,2,observed,2,&change,1,next,6,&n) && n==2);
    assert(next[0].ltk[1]==old[0].ltk[1]); /* Legacy one-sided key changes are not a generation. */
    change.flags|=VG_BOND_WRITTEN_PEER;
    assert(vg_bond_reconcile(old,2,observed,2,&change,1,next,6,&n) && n==2);
    assert(next[0].ltk[1]==observed[0].ltk[1]);
    observed[1].flags &= (uint8_t)~VG_BOND_LTK;
    assert(vg_bond_is_coherent(observed,2)); /* IRK-only legacy central material. */
    assert(vg_bond_reconcile(NULL,0,observed,1,&change,1,next,6,&n) && n==0);
    assert(vg_bond_reconcile(NULL,0,observed,2,&change,1,next,6,&n) && n==2);
}

typedef struct {
    unsigned calls, waits, wait_ms[2], succeed_on;
    uint8_t attempted[3];
    bool replace_during_wait;
    vg_bond_job_t mailbox;
} worker_t;
static bool rx_job(void *cookie, vg_bond_job_t *job, unsigned wait_ms)
{
    worker_t *w=cookie;
    if (!wait_ms) return false;
    assert(w->waits<2);
    w->wait_ms[w->waits++]=wait_ms;
    if (!w->replace_during_wait) return false;
    *job=w->mailbox;
    memset(&w->mailbox,0,sizeof(w->mailbox));
    w->replace_during_wait=false;
    return true;
}
static int save_job(void *cookie, const vg_bond_job_t *job)
{
    worker_t *w=cookie;
    assert(w->calls<3);
    w->attempted[w->calls++]=job->bytes[0];
    return w->calls == w->succeed_on ? 0 : 17;
}
static void retries(void)
{
    vg_bond_job_t initial = {.size=1,.bytes={41}};
    worker_t w={0};
    assert(vg_bond_commit_bounded(&initial,rx_job,save_job,&w)==17);
    assert(w.calls==3 && w.waits==2 && w.wait_ms[0]==200 && w.wait_ms[1]==400);
    assert(w.attempted[0]==41 && w.attempted[2]==41);
    w=(worker_t){.succeed_on=2,.replace_during_wait=true,.mailbox={.size=1,.bytes={42}}};
    assert(vg_bond_commit_bounded(&initial,rx_job,save_job,&w)==0);
    assert(w.calls==2 && w.waits==1 && w.attempted[0]==41 && w.attempted[1]==42);
    assert(initial.bytes[0]==42 && w.mailbox.bytes[0]==0); /* Independent by-value copies. */
    initial.size=VG_BOND_MAX_BLOB+1;
    assert(vg_bond_commit_bounded(&initial,rx_job,save_job,&w)==-1);
}

int main(void)
{
    uint8_t blob[VG_BOND_MAX_BLOB];
    vg_bond_record_t in[VG_BOND_MAX_RECORDS+1], out[VG_BOND_MAX_RECORDS];
    for (uint8_t i=0; i < VG_BOND_MAX_RECORDS; ++i)
        in[i]=record(i%2 ? VG_BOND_PEER : VG_BOND_OUR, (uint8_t)(i/2));
    size_t n=vg_bond_encode(in, VG_BOND_MAX_RECORDS, blob, sizeof(blob));
    assert(n==sizeof(blob));
    size_t count=0;
    assert(vg_bond_decode(blob,n,out,VG_BOND_MAX_RECORDS,&count) && count==VG_BOND_MAX_RECORDS);
    for (size_t i=0; i<count; ++i) {
        assert(out[i].kind==in[i].kind && out[i].addr_type==in[i].addr_type);
        assert(memcmp(out[i].addr,in[i].addr,6)==0);
        assert(out[i].flags==in[i].flags && out[i].key_size==16);
        assert(out[i].ediv==0x1234 && out[i].bond_count==42);
        assert(out[i].rand_num==UINT64_C(0x1020304050607080) && out[i].sign_counter==12345);
        assert(memcmp(out[i].ltk,in[i].ltk,16)==0 && memcmp(out[i].irk,in[i].irk,16)==0);
        for (size_t j=0;j<16;++j) assert(out[i].csrk[j]==0);
    }
    /* Every single-byte corruption, incompatible version and truncated prefix fails. */
    for (size_t i=0; i<n; ++i) {
        blob[i]^=0x01;
        assert(!vg_bond_decode(blob,n,out,VG_BOND_MAX_RECORDS,&count) && count==0);
        blob[i]^=0x01;
        assert(!vg_bond_decode(blob,i,out,VG_BOND_MAX_RECORDS,&count));
    }
    assert(!vg_bond_decode(blob,n,out,VG_BOND_MAX_RECORDS-1,&count));
    assert(vg_bond_encode(in, VG_BOND_MAX_RECORDS+1, blob, sizeof(blob))==0);
    assert(vg_bond_encode(in, 1, blob, VG_BOND_HEADER_SIZE)==0);
    in[1]=in[0];
    assert(vg_bond_encode(in,2,blob,sizeof(blob))==0);
    in[0].key_size=32;
    assert(vg_bond_encode(in,1,blob,sizeof(blob))==0);
    n=vg_bond_encode(NULL,0,blob,sizeof(blob));
    assert(n==VG_BOND_HEADER_SIZE && vg_bond_decode(blob,n,NULL,0,&count) && count==0);
    reconciliation();
    retries();
    puts("ViceGrid coherent bond codec/reconcile: round trip, bounds, corruption, duplicate, deletion, generation and bounded worker retry PASS");
}
