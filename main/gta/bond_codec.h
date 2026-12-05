#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum {
    VG_BOND_OUR = 1, VG_BOND_PEER = 2, VG_BOND_MAX_RECORDS = 6,
    VG_BOND_RECORD_SIZE = 74, VG_BOND_HEADER_SIZE = 12,
    VG_BOND_MAX_BLOB = VG_BOND_HEADER_SIZE + VG_BOND_MAX_RECORDS * VG_BOND_RECORD_SIZE
};
enum {
    VG_BOND_LTK = 1, VG_BOND_IRK = 2, VG_BOND_CSRK = 4,
    VG_BOND_AUTH = 8, VG_BOND_SC = 16
};
typedef struct {
    uint8_t kind, addr_type, addr[6], key_size, flags;
    uint16_t ediv, bond_count;
    uint64_t rand_num;
    uint8_t ltk[16], irk[16], csrk[16];
    uint32_t sign_counter;
} vg_bond_record_t;

size_t vg_bond_encode(const vg_bond_record_t *records, size_t count,
                      uint8_t *blob, size_t capacity);
bool vg_bond_decode(const uint8_t *blob, size_t size,
                    vg_bond_record_t *records, size_t capacity, size_t *count);

/* Per-peer successful RAM changes collected during one host event batch. */
enum { VG_BOND_WRITTEN_OUR = 1, VG_BOND_WRITTEN_PEER = 2, VG_BOND_DELETED = 4 };
typedef struct { uint8_t addr_type, addr[6], flags; } vg_bond_change_t;

/* Last reusable snapshot + current RAM + mutations -> one reusable snapshot.
 * Only complete/corroborated generations are promoted. Discard a previously
 * durable peer only on an explicit successful deletion or healthy replacement. */
bool vg_bond_reconcile(const vg_bond_record_t *stable, size_t stable_count,
                       const vg_bond_record_t *observed, size_t observed_count,
                       const vg_bond_change_t *changes, size_t change_count,
                       vg_bond_record_t *next, size_t capacity, size_t *next_count);
bool vg_bond_is_coherent(const vg_bond_record_t *records, size_t count);

/* A mailbox owns a copy, never a pointer to a host-event or stack snapshot. */
typedef struct { size_t size; uint8_t bytes[VG_BOND_MAX_BLOB]; } vg_bond_job_t;
typedef bool vg_bond_receive_fn(void *context, vg_bond_job_t *newer, unsigned wait_ms);
typedef int vg_bond_commit_fn(void *context, const vg_bond_job_t *job);
/* The caller is the dedicated storage task. Nonzero is the final commit error. */
int vg_bond_commit_bounded(vg_bond_job_t *job, vg_bond_receive_fn *receive,
                            vg_bond_commit_fn *commit, void *context);
