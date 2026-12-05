#include "bond_codec.h"
#include <string.h>

static void put(uint8_t *p, uint64_t value, unsigned n)
{
    while (n--) { *p++ = (uint8_t)value; value >>= 8; }
}
static uint64_t get(const uint8_t *p, unsigned n)
{
    uint64_t out = 0;
    while (n) { --n; out = (out << 8) | p[n]; }
    return out;
}
static uint32_t crc(const uint8_t *p, size_t n)
{
    uint32_t out = UINT32_MAX;
    for (size_t i = 0; i < n; ++i) {
        /* The checksum field is zero during calculation. */
        out ^= (i >= 8 && i < 12) ? 0 : p[i];
        for (unsigned j = 0; j < 8; ++j)
            out = (out >> 1) ^ ((out & 1U) ? UINT32_C(0xedb88320) : 0);
    }
    return ~out;
}
static bool validate(const vg_bond_record_t *r, size_t count)
{
    size_t our = 0, peers = 0;
    for (size_t i = 0; i < count; ++i) {
        if (r[i].kind == VG_BOND_OUR) ++our;
        else if (r[i].kind == VG_BOND_PEER) ++peers;
        else return false;
        if (our > VG_BOND_MAX_RECORDS / 2 || peers > VG_BOND_MAX_RECORDS / 2 ||
            r[i].addr_type > 1 || r[i].flags >= 32 ||
            ((r[i].flags & VG_BOND_LTK) && (r[i].key_size < 7 || r[i].key_size > 16)))
            return false;
        for (size_t j = 0; j < i; ++j)
            if (r[i].kind == r[j].kind && r[i].addr_type == r[j].addr_type &&
                memcmp(r[i].addr, r[j].addr, sizeof(r[i].addr)) == 0)
                return false;
    }
    return true;
}
size_t vg_bond_encode(const vg_bond_record_t *r, size_t count,
                      uint8_t *blob, size_t capacity)
{
    if (!blob || (count && !r) || count > VG_BOND_MAX_RECORDS ||
        !validate(r, count)) return 0;
    const size_t size = VG_BOND_HEADER_SIZE + count * VG_BOND_RECORD_SIZE;
    if (size > capacity) return 0;
    memset(blob, 0, size);
    memcpy(blob, "VGBD", 4);
    blob[4] = 1;
    blob[5] = (uint8_t)count;
    for (size_t i = 0; i < count; ++i) {
        uint8_t *p = blob + VG_BOND_HEADER_SIZE + i * VG_BOND_RECORD_SIZE;
        p[0] = r[i].kind; p[1] = r[i].addr_type;
        memcpy(p + 2, r[i].addr, 6);
        p[8] = r[i].key_size; p[9] = r[i].flags;
        put(p + 10, r[i].ediv, 2);
        put(p + 12, r[i].rand_num, 8);
        if (r[i].flags & VG_BOND_LTK) memcpy(p + 20, r[i].ltk, 16);
        if (r[i].flags & VG_BOND_IRK) memcpy(p + 36, r[i].irk, 16);
        if (r[i].flags & VG_BOND_CSRK) memcpy(p + 52, r[i].csrk, 16);
        put(p + 68, r[i].sign_counter, 4);
        put(p + 72, r[i].bond_count, 2);
    }
    put(blob + 8, crc(blob, size), 4);
    return size;
}
bool vg_bond_decode(const uint8_t *blob, size_t size, vg_bond_record_t *r,
                    size_t capacity, size_t *count)
{
    if (!count) return false;
    *count = 0;
    if (!blob || size < VG_BOND_HEADER_SIZE || size > VG_BOND_MAX_BLOB ||
        memcmp(blob, "VGBD", 4) || blob[4] != 1 || blob[6] || blob[7] ||
        blob[5] > VG_BOND_MAX_RECORDS || blob[5] > capacity ||
        (blob[5] && !r) || size != VG_BOND_HEADER_SIZE + (size_t)blob[5] * VG_BOND_RECORD_SIZE ||
        get(blob + 8, 4) != crc(blob, size))
        return false;
    for (size_t i = 0; i < blob[5]; ++i) {
        const uint8_t *p = blob + VG_BOND_HEADER_SIZE + i * VG_BOND_RECORD_SIZE;
        memset(&r[i], 0, sizeof(r[i]));
        r[i].kind = p[0]; r[i].addr_type = p[1];
        memcpy(r[i].addr, p + 2, 6);
        r[i].key_size = p[8]; r[i].flags = p[9];
        r[i].ediv = (uint16_t)get(p + 10, 2);
        r[i].rand_num = get(p + 12, 8);
        if (r[i].flags & VG_BOND_LTK) memcpy(r[i].ltk, p + 20, 16);
        if (r[i].flags & VG_BOND_IRK) memcpy(r[i].irk, p + 36, 16);
        if (r[i].flags & VG_BOND_CSRK) memcpy(r[i].csrk, p + 52, 16);
        r[i].sign_counter = (uint32_t)get(p + 68, 4);
        r[i].bond_count = (uint16_t)get(p + 72, 2);
    }
    if (!validate(r, blob[5])) {
        if (blob[5]) memset(r, 0, (size_t)blob[5] * sizeof(*r));
        return false;
    }
    *count = blob[5];
    return true;
}

static bool same_id(const vg_bond_record_t *a, const vg_bond_record_t *b)
{
    return a->addr_type == b->addr_type && !memcmp(a->addr,b->addr,sizeof(a->addr));
}
static const vg_bond_record_t *find(const vg_bond_record_t *r, size_t n,
                                    const vg_bond_record_t *key, uint8_t kind)
{
    for (size_t i=0; i<n; ++i)
        if (r[i].kind == kind && same_id(&r[i],key)) return &r[i];
    return NULL;
}
static bool coherent_pair(const vg_bond_record_t *our, const vg_bond_record_t *peer)
{
    if (!our || !peer || !(our->flags & VG_BOND_LTK) || !same_id(our,peer)) return false;
    if (our->flags & VG_BOND_SC) {
        /* LE SC derives one LTK at both ends. Legacy distribution is directional. */
        return (peer->flags & (VG_BOND_LTK|VG_BOND_SC)) == (VG_BOND_LTK|VG_BOND_SC) &&
               our->key_size == peer->key_size &&
               !our->ediv && !peer->ediv && !our->rand_num && !peer->rand_num &&
               ((our->flags ^ peer->flags) & VG_BOND_AUTH) == 0 &&
               !memcmp(our->ltk,peer->ltk,sizeof(our->ltk));
    }
    /* Legacy central may only distribute an IRK, or an independent LTK.
     * Generation is checked separately against same-batch RAM mutations. */
    return !(peer->flags & VG_BOND_SC) &&
           (!(peer->flags & VG_BOND_LTK) || ((our->flags ^ peer->flags) & VG_BOND_AUTH) == 0);
}
bool vg_bond_is_coherent(const vg_bond_record_t *r, size_t n)
{
    if ((n && !r) || n > VG_BOND_MAX_RECORDS || !validate(r,n)) return false;
    for (size_t i=0; i<n; ++i) {
        const vg_bond_record_t *our = r[i].kind == VG_BOND_OUR ? &r[i] : find(r,n,&r[i],VG_BOND_OUR);
        const vg_bond_record_t *peer = r[i].kind == VG_BOND_PEER ? &r[i] : find(r,n,&r[i],VG_BOND_PEER);
        if (!coherent_pair(our,peer)) return false;
    }
    return true;
}
static bool same_material(const vg_bond_record_t *a, const vg_bond_record_t *b)
{
    if (!a || !b || a->flags != b->flags || a->key_size != b->key_size ||
        a->ediv != b->ediv || a->rand_num != b->rand_num) return false;
    return (!(a->flags & VG_BOND_LTK) || !memcmp(a->ltk,b->ltk,sizeof(a->ltk))) &&
           (!(a->flags & VG_BOND_IRK) || !memcmp(a->irk,b->irk,sizeof(a->irk))) &&
           (!(a->flags & VG_BOND_CSRK) || !memcmp(a->csrk,b->csrk,sizeof(a->csrk)));
}
static unsigned changed(const vg_bond_record_t *key, const vg_bond_change_t *c, size_t n)
{
    for (size_t i=0; i<n; ++i)
        if (c[i].addr_type == key->addr_type && !memcmp(c[i].addr,key->addr,sizeof(key->addr)))
            return c[i].flags;
    return 0;
}
static bool approved_pair(const vg_bond_record_t *our, const vg_bond_record_t *peer,
                          const vg_bond_record_t *old_our, const vg_bond_record_t *old_peer,
                          unsigned marks)
{
    return coherent_pair(our,peer) &&
           (((marks & (VG_BOND_WRITTEN_OUR|VG_BOND_WRITTEN_PEER)) ==
             (VG_BOND_WRITTEN_OUR|VG_BOND_WRITTEN_PEER)) ||
             (same_material(our,old_our) && same_material(peer,old_peer)));
}
static bool add_pair(vg_bond_record_t *r, size_t capacity, size_t *n,
                     const vg_bond_record_t *our, const vg_bond_record_t *peer)
{
    if (*n + 2 > capacity || *n + 2 > VG_BOND_MAX_RECORDS) return false;
    r[(*n)++] = *our;
    r[(*n)++] = *peer;
    return true;
}
bool vg_bond_reconcile(const vg_bond_record_t *stable, size_t stable_count,
                       const vg_bond_record_t *observed, size_t observed_count,
                       const vg_bond_change_t *changes, size_t change_count,
                       vg_bond_record_t *next, size_t capacity, size_t *next_count)
{
    if (!next_count) return false;
    *next_count = 0;
    if (!next || (observed_count && !observed) || observed_count > VG_BOND_MAX_RECORDS ||
        (change_count && !changes) || !vg_bond_is_coherent(stable,stable_count) ||
        !validate(observed,observed_count)) return false;
    for (size_t i=0; i<stable_count; ++i) {
        const vg_bond_record_t *old = &stable[i];
        if (old->kind != VG_BOND_OUR) continue;
        const vg_bond_record_t *old_peer = find(stable,stable_count,old,VG_BOND_PEER);
        const vg_bond_record_t *our = find(observed,observed_count,old,VG_BOND_OUR);
        const vg_bond_record_t *peer = find(observed,observed_count,old,VG_BOND_PEER);
        unsigned marks = changed(old,changes,change_count);
        /* Explicit delete must clear that generation. An identical-looking
         * stale half is never sufficient to recreate a deleted association. */
        if ((marks & VG_BOND_DELETED) &&
            (marks & (VG_BOND_WRITTEN_OUR|VG_BOND_WRITTEN_PEER)) !=
             (VG_BOND_WRITTEN_OUR|VG_BOND_WRITTEN_PEER)) continue;
        if (approved_pair(our,peer,old,old_peer,marks)) {
            if (!add_pair(next,capacity,next_count,our,peer)) return false;
        } else if (!(marks & VG_BOND_DELETED)) {
            if (!add_pair(next,capacity,next_count,old,old_peer)) return false;
        }
    }
    for (size_t i=0; i<observed_count; ++i) {
        const vg_bond_record_t *our = &observed[i];
        if (our->kind != VG_BOND_OUR || find(stable,stable_count,our,VG_BOND_OUR)) continue;
        const vg_bond_record_t *peer = find(observed,observed_count,our,VG_BOND_PEER);
        if (approved_pair(our,peer,NULL,NULL,changed(our,changes,change_count)) &&
            !add_pair(next,capacity,next_count,our,peer)) return false;
    }
    return true;
}

int vg_bond_commit_bounded(vg_bond_job_t *job, vg_bond_receive_fn *receive,
                            vg_bond_commit_fn *commit, void *context)
{
    if (!job || !receive || !commit || !job->size || job->size > VG_BOND_MAX_BLOB) return -1;
    const unsigned max_attempts=3;
    int error=-1;
    for (unsigned attempt=0; attempt<max_attempts; ++attempt) {
        /* A successful receive replaces the by-value snapshot; on timeout,
         * receive must leave the caller-owned job unchanged. */
        (void)receive(context,job,0);
        if (!job->size || job->size > VG_BOND_MAX_BLOB) return -1;
        error=commit(context,job);
        if (!error) return 0;
        if (attempt + 1 < max_attempts)
            (void)receive(context,job,200U << attempt);
    }
    return error;
}
