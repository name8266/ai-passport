#include "bond_store.h"
#include "bond_codec.h"
#include "esp_log.h"
#include "nvs.h"
#include "sdkconfig.h"
#include "host/ble_hs.h"
#include "host/ble_store.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "nimble/nimble_npl.h"
#include "nimble/nimble_port.h"
#include <string.h>

#if defined(CONFIG_BT_NIMBLE_NVS_PERSIST) && CONFIG_BT_NIMBLE_NVS_PERSIST
#error "ViceGrid must not open the default NimBLE NVS namespace"
#endif

#define NAMESPACE "vicegrid_ble"
#define BLOB_KEY "bonds_v1"
static const char *TAG = "vice_bond";
_Static_assert(BLE_STORE_OBJ_TYPE_OUR_SEC == VG_BOND_OUR &&
               BLE_STORE_OBJ_TYPE_PEER_SEC == VG_BOND_PEER, "Bond type ABI changed");
#if MYNEWT_VAL(BLE_STORE_MAX_BONDS)
_Static_assert(MYNEWT_VAL(BLE_STORE_MAX_BONDS) <= VG_BOND_MAX_RECORDS / 2,
               "Update the ViceGrid flash store cap before increasing BLE bonds");
#endif
static ble_store_read_fn *s_ram_read;
static ble_store_write_fn *s_ram_write;
static ble_store_delete_fn *s_ram_delete;
static struct ble_npl_event s_flush_event;

/* Retain only as much as the stock RAM store supports. No application frames. */
typedef struct {
    vg_bond_record_t records[VG_BOND_MAX_RECORDS];
    size_t count;
    bool overflow;
} snapshot_t;
/* Only the host event task updates these snapshots; boot initializes them before it starts. */
static snapshot_t s_observed, s_stable, s_next;
static vg_bond_job_t s_job;
static QueueHandle_t s_jobs;
enum { MAX_CHANGES = VG_BOND_MAX_RECORDS * 2 };
static vg_bond_change_t s_changes[MAX_CHANGES];
static size_t s_change_count;
static bool s_change_overflow, s_snapshot_loaded;

static int append_record(int type, union ble_store_value *value, void *cookie)
{
    snapshot_t *snap = cookie;
    if (snap->count >= VG_BOND_MAX_RECORDS) { snap->overflow = true; return 1; }
    const struct ble_store_value_sec *v = &value->sec;
    vg_bond_record_t *r = &snap->records[snap->count++];
    r->kind = (uint8_t)type;
    r->addr_type = v->peer_addr.type;
    memcpy(r->addr, v->peer_addr.val, sizeof(r->addr));
    r->flags = (v->ltk_present ? VG_BOND_LTK : 0) | (v->irk_present ? VG_BOND_IRK : 0) |
               (v->csrk_present ? VG_BOND_CSRK : 0) | (v->authenticated ? VG_BOND_AUTH : 0) |
               (v->sc ? VG_BOND_SC : 0);
    r->key_size = v->key_size; r->ediv = v->ediv; r->rand_num = v->rand_num;
    if (v->ltk_present) memcpy(r->ltk, v->ltk, sizeof(r->ltk));
    if (v->irk_present) memcpy(r->irk, v->irk, sizeof(r->irk));
    if (v->csrk_present) memcpy(r->csrk, v->csrk, sizeof(r->csrk));
    r->sign_counter = v->sign_counter;
#if MYNEWT_VAL(BLE_STORE_MAX_BONDS)
    r->bond_count = v->bond_count;
#endif
    return 0;
}

static int commit(void *unused, const vg_bond_job_t *job)
{
    (void)unused;
    nvs_handle_t h;
    esp_err_t err = nvs_open(NAMESPACE, NVS_READWRITE, &h);
    if (err != ESP_OK) return err;
    err = nvs_set_blob(h, BLOB_KEY, job->bytes, job->size);
    if (err == ESP_OK) err = nvs_commit(h);
    nvs_close(h);
    if (err == ESP_OK)
        ESP_LOGI(TAG, "Bond snapshot committed: pairs=%u", (unsigned)job->bytes[5] / 2);
    return err;
}

static bool receive(void *unused, vg_bond_job_t *job, unsigned wait_ms)
{
    (void)unused;
    return xQueueReceive(s_jobs, job, pdMS_TO_TICKS(wait_ms)) == pdTRUE;
}
static void save_worker(void *unused)
{
    (void)unused;
    vg_bond_job_t job;
    for (;;) {
        if (xQueueReceive(s_jobs, &job, portMAX_DELAY) != pdTRUE) continue;
        const int err = vg_bond_commit_bounded(&job, receive, commit, NULL);
        if (err) ESP_LOGW(TAG, "Bond save failed after bounded retries; current session remains usable: 0x%x",
                          (unsigned)err);
        memset(&job, 0, sizeof(job));
    }
}

static void flush_snapshot(struct ble_npl_event *event)
{
    (void)event;
    memset(&s_observed, 0, sizeof(s_observed));
    memset(&s_next, 0, sizeof(s_next));
    if (s_change_overflow ||
        ble_store_iterate(BLE_STORE_OBJ_TYPE_OUR_SEC, append_record, &s_observed) ||
        ble_store_iterate(BLE_STORE_OBJ_TYPE_PEER_SEC, append_record, &s_observed) ||
        s_observed.overflow) {
        ESP_LOGW(TAG, "Bond snapshot unavailable; previous snapshot retained");
        goto out;
    }
    if (!vg_bond_reconcile(s_stable.records, s_stable.count, s_observed.records, s_observed.count,
                           s_changes, s_change_count, s_next.records, VG_BOND_MAX_RECORDS,
                           &s_next.count)) {
        ESP_LOGW(TAG, "Bond snapshot invalid; previous snapshot retained");
        goto out;
    }
    s_job.size = vg_bond_encode(s_next.records, s_next.count, s_job.bytes, sizeof(s_job.bytes));
    if (!s_job.size) goto out;
    ESP_LOGI(TAG, "Bond snapshot prepared: security_records=%u coherent_pairs=%u",
             (unsigned)s_observed.count, (unsigned)s_next.count / 2);
    if (xQueueOverwrite(s_jobs, &s_job) == pdTRUE)
        s_stable = s_next;
out:
    memset(&s_job, 0, sizeof(s_job));
    memset(&s_observed, 0, sizeof(s_observed));
    memset(&s_next, 0, sizeof(s_next));
    memset(s_changes, 0, sizeof(s_changes));
    s_change_count = 0;
    s_change_overflow = false;
}

static bool supported(int type)
{
    return type == BLE_STORE_OBJ_TYPE_OUR_SEC || type == BLE_STORE_OBJ_TYPE_PEER_SEC;
}
static void record_change(const ble_addr_t *addr, uint8_t flags)
{
    size_t i;
    for (i=0; i<s_change_count; ++i)
        if (s_changes[i].addr_type == addr->type &&
            !memcmp(s_changes[i].addr,addr->val,sizeof(s_changes[i].addr))) break;
    if (i == s_change_count) {
        if (i >= MAX_CHANGES) { s_change_overflow = true; return; }
        ++s_change_count;
        s_changes[i].addr_type = addr->type;
        memcpy(s_changes[i].addr,addr->val,sizeof(s_changes[i].addr));
    }
    /* Earlier writes do not satisfy the fresh-generation requirement after a delete. */
    if (flags & VG_BOND_DELETED) s_changes[i].flags = VG_BOND_DELETED;
    else s_changes[i].flags |= flags;
    ble_npl_eventq_put(nimble_port_get_dflt_eventq(), &s_flush_event);
}
static int write_and_schedule(int type, const union ble_store_value *v)
{
    int rc = s_ram_write(type, v);
    if (!rc && supported(type))
        record_change(&v->sec.peer_addr, type == BLE_STORE_OBJ_TYPE_OUR_SEC ?
                      VG_BOND_WRITTEN_OUR : VG_BOND_WRITTEN_PEER);
    return rc;
}
static int delete_and_schedule(int type, const union ble_store_key *k)
{
    /* Preserve the concrete identity even when the stock caller used ANY and idx.
     * Direct RAM callback, not the locking public API. */
    union ble_store_value old = {0};
    bool have_id = supported(type) && s_ram_read(type, k, &old) == 0;
    int rc = s_ram_delete(type, k);
    if (!rc && have_id) record_change(&old.sec.peer_addr, VG_BOND_DELETED);
    return rc;
}

static void restore_order(snapshot_t *snap)
{
    /* The RAM store assigns a fresh bond_count in insertion order. Preserve
     * relative eviction age within each category across restart. */
    for (size_t i = 1; i < snap->count; ++i) {
        vg_bond_record_t item = snap->records[i];
        size_t j = i;
        while (j && (snap->records[j - 1].kind > item.kind ||
                     (snap->records[j - 1].kind == item.kind &&
                      snap->records[j - 1].bond_count > item.bond_count))) {
            snap->records[j] = snap->records[j - 1];
            --j;
        }
        snap->records[j] = item;
    }
}

static int replay_record(const vg_bond_record_t *r)
{
    union ble_store_value value = {0};
    struct ble_store_value_sec *v = &value.sec;
    v->peer_addr.type = r->addr_type;
    memcpy(v->peer_addr.val, r->addr, sizeof(r->addr));
    v->key_size = r->key_size; v->ediv = r->ediv; v->rand_num = r->rand_num;
    v->ltk_present = !!(r->flags & VG_BOND_LTK);
    v->irk_present = !!(r->flags & VG_BOND_IRK);
    v->csrk_present = !!(r->flags & VG_BOND_CSRK);
    v->authenticated = !!(r->flags & VG_BOND_AUTH);
    v->sc = !!(r->flags & VG_BOND_SC);
    if (v->ltk_present) memcpy(v->ltk, r->ltk, sizeof(v->ltk));
    if (v->irk_present) memcpy(v->irk, r->irk, sizeof(v->irk));
    if (v->csrk_present) memcpy(v->csrk, r->csrk, sizeof(v->csrk));
    v->sign_counter = r->sign_counter;
#if MYNEWT_VAL(BLE_STORE_MAX_BONDS)
    v->bond_count = r->bond_count;
#endif
    /* In this lifecycle NimBLE already ran its stock restore-IRKs pass,
     * so use the public peer helper to restore each IRK to the controller
     * resolving list. The stock write callback is still installed here. */
    return r->kind == BLE_STORE_OBJ_TYPE_PEER_SEC ? ble_store_write_peer_sec(v)
                                                   : s_ram_write(r->kind, &value);
}

static void load_snapshot_once(void)
{
    if (s_snapshot_loaded) return;
    s_snapshot_loaded = true;
    nvs_handle_t h;
    esp_err_t err = nvs_open(NAMESPACE, NVS_READONLY, &h);
    if (err == ESP_OK) {
        size_t size = sizeof(s_job.bytes);
        err = nvs_get_blob(h, BLOB_KEY, s_job.bytes, &size);
        nvs_close(h);
        if (err == ESP_OK) {
            if (!vg_bond_decode(s_job.bytes, size, s_stable.records, VG_BOND_MAX_RECORDS, &s_stable.count) ||
                !vg_bond_is_coherent(s_stable.records, s_stable.count)) {
                memset(&s_stable, 0, sizeof(s_stable));
                ESP_LOGW(TAG, "Stored bond snapshot ignored: invalid, incomplete or unsupported");
            }

        } else if (err != ESP_ERR_NVS_NOT_FOUND) {
            ESP_LOGW(TAG, "Stored bond snapshot unavailable: 0x%x", (unsigned)err);
        }
    } else if (err != ESP_ERR_NVS_NOT_FOUND) {
        ESP_LOGW(TAG, "Bond namespace not readable: 0x%x", (unsigned)err);
    }
    memset(&s_job, 0, sizeof(s_job));
    ESP_LOGI(TAG, "Bond snapshot loaded: pairs=%u", (unsigned)s_stable.count / 2);
}

static void restore_snapshot(void)
{
    restore_order(&s_stable);
    unsigned controller_irk = 0;
    for (size_t i = 0; i < s_stable.count; ++i) {
        const vg_bond_record_t *r = &s_stable.records[i];
        int rc = replay_record(r);
        if (!rc) {
            if (r->kind == VG_BOND_PEER && (r->flags & VG_BOND_IRK))
                ++controller_irk;
            continue;
        }
        /* A controller IRK update can fail after a successful RAM store.
         * Remove the failing entry and all already loaded security records;
         * do not invalidate the previous durable image on this failure. */
        for (size_t j = 0; j <= i; ++j) {
            const vg_bond_record_t *held = &s_stable.records[j];
            union ble_store_key key = {0};
            key.sec.peer_addr.type = held->addr_type;
            memcpy(key.sec.peer_addr.val, held->addr, sizeof(held->addr));
            (void)s_ram_delete(held->kind, &key);
        }
        ESP_LOGW(TAG, "Bond replay failed: status=%d; no partial security records retained", rc);
        return;
    }
    ESP_LOGI(TAG, "Bond restore complete: pairs=%u controller_irks=%u",
             (unsigned)s_stable.count / 2, controller_irk);
}

void vice_bond_store_on_sync(void)
{
    /* ESP-IDF 5.5.3 dynamic-store privacy bringup reinitializes the stock
     * callbacks and clears RAM. Attach here, not before nimble_port_run().
     * If a future IDF preserves the callbacks across sync, its stock IRK
     * restore has already run and the live RAM store should not be replayed. */
    if (ble_hs_cfg.store_write_cb == write_and_schedule &&
        ble_hs_cfg.store_delete_cb == delete_and_schedule) {
        ESP_LOGI(TAG, "Bond hooks already attached after host sync");
        return;
    }
    s_ram_read = ble_hs_cfg.store_read_cb;
    s_ram_write = ble_hs_cfg.store_write_cb;
    s_ram_delete = ble_hs_cfg.store_delete_cb;
    if (!s_ram_read || !s_ram_write || !s_ram_delete ||
        s_ram_write == write_and_schedule || s_ram_delete == delete_and_schedule) {
        ESP_LOGW(TAG, "Bond hooks could not attach to initialized RAM store");
        return;
    }
    load_snapshot_once();
    restore_snapshot();
    if (!s_jobs) {
        s_jobs = xQueueCreate(1, sizeof(vg_bond_job_t));
        if (!s_jobs || xTaskCreate(save_worker, "vice_bond", 3584, NULL, 2, NULL) != pdPASS) {
            if (s_jobs) vQueueDelete(s_jobs);
            s_jobs = NULL;
            ESP_LOGW(TAG, "Bond writer unavailable; retaining current RAM pairing");
            return;
        }
        ble_npl_event_init(&s_flush_event, flush_snapshot, NULL);
    }
    memset(s_changes, 0, sizeof(s_changes));
    s_change_count = 0;
    s_change_overflow = false;
    ble_hs_cfg.store_write_cb = write_and_schedule;
    ble_hs_cfg.store_delete_cb = delete_and_schedule;
    ESP_LOGI(TAG, "Bond hooks attached after host sync");
}
