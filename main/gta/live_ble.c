#include "bond_store.h"
#include "live_ble.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "nvs_flash.h"
#include "os/os_mbuf.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
#include <string.h>

/* Stock RAM store; persistence is isolated in ViceGrid’s own NVS namespace. */
extern void ble_store_config_init(void);

static const char *TAG = "vice_ble";
static const char *NAME = "ViceGrid";
static const ble_uuid128_t SERVICE = BLE_UUID128_INIT(
    0xa1, 0x30, 0xe5, 0xf7, 0xa7, 0xaa, 0xdb, 0xbb, 0x45, 0x46, 0x5c, 0x49, 0x00, 0x6e, 0x50, 0xfe);
static const ble_uuid128_t RX = BLE_UUID128_INIT(
    0xa1, 0x30, 0xe5, 0xf7, 0xa7, 0xaa, 0xdb, 0xbb, 0x45, 0x46, 0x5c, 0x49, 0x01, 0x6e, 0x50, 0xfe);
/* Unprotected version byte only; route writes continue to require encryption. */
static const ble_uuid128_t CAPABILITY = BLE_UUID128_INIT(
    0xa1, 0x30, 0xe5, 0xf7, 0xa7, 0xaa, 0xdb, 0xbb, 0x45, 0x46, 0x5c, 0x49, 0x02, 0x6e, 0x50, 0xfe);
static uint8_t s_addr;
static QueueHandle_t s_updates;
static gta_live_receiver_t s_receiver;
static bool s_connected;
static bool s_logged_write;

static uint32_t clock_ms(void) { return (uint32_t)(esp_timer_get_time() / 1000); }
static void status(void)
{
    gta_live_update_t snapshot = {.connected = s_connected};
    if (s_updates) xQueueOverwrite(s_updates, &snapshot);
}
static int rx_write(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctx, void *arg)
{
    (void)conn; (void)attr; (void)arg;
    uint8_t buf[GTA_PKT_MAX];
    uint16_t n = 0;
    if (ctx->op != BLE_GATT_ACCESS_OP_WRITE_CHR ||
        ble_hs_mbuf_to_flat(ctx->om, buf, sizeof(buf), &n)) return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    gta_live_update_t out = {.connected = s_connected, .received = clock_ms(), .valid = true};
    int result = gta_live_decode(&s_receiver, buf, n, out.received, &out.frame);
    if (result < 0) return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    if (!s_logged_write) {
        s_logged_write = true;
        ESP_LOGI(TAG, "First encrypted navigation write accepted");
    }
    if (result == 1) xQueueOverwrite(s_updates, &out);
    if (result == 2) status();
    return 0;
}
static int capability_read(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctx, void *arg)
{
    (void)conn; (void)attr; (void)arg;
    if (ctx->op != BLE_GATT_ACCESS_OP_READ_CHR) return BLE_ATT_ERR_UNLIKELY;
    const uint8_t version = GTA_LIVE_PROTOCOL_VERSION;
    return os_mbuf_append(ctx->om, &version, sizeof(version)) ? BLE_ATT_ERR_INSUFFICIENT_RES : 0;
}
static const struct ble_gatt_chr_def CHARS[] = {
    {.uuid = &RX.u, .access_cb = rx_write, .flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC},
    {.uuid = &CAPABILITY.u, .access_cb = capability_read, .flags = BLE_GATT_CHR_F_READ},
    {0},
};
static const struct ble_gatt_svc_def SVCS[] = {
    {.type = BLE_GATT_SVC_TYPE_PRIMARY, .uuid = &SERVICE.u, .characteristics = CHARS},
    {0},
};
static int gap_event(struct ble_gap_event *event, void *arg);
static void advertise(void)
{
    struct ble_hs_adv_fields data = {
        .flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP,
        .uuids128 = &SERVICE, .num_uuids128 = 1, .uuids128_is_complete = 1,
    };
    struct ble_hs_adv_fields name = {
        .name = (const uint8_t *)NAME, .name_len = 8, .name_is_complete = 1,
    };
    struct ble_gap_adv_params params = {
        .conn_mode = BLE_GAP_CONN_MODE_UND, .disc_mode = BLE_GAP_DISC_MODE_GEN,
    };
    int rc = ble_gap_adv_set_fields(&data);
    if (!rc) rc = ble_gap_adv_rsp_set_fields(&name);
    if (!rc) rc = ble_gap_adv_start(s_addr, NULL, BLE_HS_FOREVER, &params, gap_event, NULL);
    if (rc) ESP_LOGW(TAG, "advertise failed: %d", rc);
    else ESP_LOGI(TAG, "Connectable advertising started");
}
static int gap_event(struct ble_gap_event *event, void *arg)
{
    (void)arg;
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        ESP_LOGI(TAG, "GAP connect: status=%d handle=%u",
                 event->connect.status, (unsigned)event->connect.conn_handle);
        s_logged_write = false;
        s_connected = event->connect.status == 0;
        s_receiver.receiving = false;
        status();
        if (!s_connected) advertise();
        else {
            int rc = ble_gap_security_initiate(event->connect.conn_handle);
            if (rc && rc != BLE_HS_EALREADY) ESP_LOGW(TAG, "pairing start: %d", rc);
        }
        break;
    case BLE_GAP_EVENT_ENC_CHANGE: {
        struct ble_gap_conn_desc desc;
        int rc = ble_gap_conn_find(event->enc_change.conn_handle, &desc);
        bool encrypted = rc == 0 && desc.sec_state.encrypted;
        unsigned bonded = rc == 0 && desc.sec_state.bonded;
        ESP_LOGI(TAG, "Link encryption: status=%d encrypted=%u bonded=%u",
                 event->enc_change.status, (unsigned)encrypted, bonded);
        if (!encrypted) {
            s_receiver.receiving = false;
            status();
        }
        break;
    }
    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "GAP disconnect: reason=%d link_encrypted=%u",
                 event->disconnect.reason, (unsigned)event->disconnect.conn.sec_state.encrypted);
        s_connected = false;
        s_receiver.receiving = false;
        status();
        advertise();
        break;
    case BLE_GAP_EVENT_ADV_COMPLETE:
        if (!s_connected) advertise();
        break;
    default: break;
    }
    return 0;
}
static void on_reset(int reason)
{
    s_receiver.receiving = false;
    s_connected = false;
    status();
    ESP_LOGW(TAG, "Bluetooth reset: %d", reason);
}
static void on_sync(void)
{
    vice_bond_store_on_sync();
    if (ble_hs_util_ensure_addr(0) == 0 && ble_hs_id_infer_auto(0, &s_addr) == 0) advertise();
}
static void host_task(void *arg)
{
    (void)arg;
    nimble_port_run();
    nimble_port_freertos_deinit();
}
esp_err_t gta_ble_start(void)
{
    esp_err_t err = nvs_flash_init();
    if (err != ESP_OK) return err; /* Never erase user data to recover NVS. */
    s_updates = xQueueCreate(1, sizeof(gta_live_update_t));
    if (!s_updates) return ESP_ERR_NO_MEM;
    err = nimble_port_init();
    if (err != ESP_OK) goto fail;
    ble_svc_gap_init();
    ble_svc_gatt_init();
    /* Keep encrypted navigation pairing across reboots. Only bond material
     * is saved in ViceGrid’s own namespace, not route or location data. */
    ble_hs_cfg.sm_io_cap = BLE_HS_IO_NO_INPUT_OUTPUT;
    ble_hs_cfg.sm_bonding = 1;
    ble_hs_cfg.sm_sc = 1;
    ble_hs_cfg.sm_our_key_dist |= BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    ble_hs_cfg.sm_their_key_dist |= BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    ble_hs_cfg.store_status_cb = ble_store_util_status_rr;
    int rc = ble_svc_gap_device_name_set(NAME);
    if (!rc) rc = ble_gatts_count_cfg(SVCS);
    if (!rc) rc = ble_gatts_add_svcs(SVCS);
    if (rc) {
        (void)nimble_port_deinit();
        err = ESP_FAIL;
        goto fail;
    }
    ble_hs_cfg.sync_cb = on_sync;
    ble_hs_cfg.reset_cb = on_reset;
    ble_store_config_init();
    nimble_port_freertos_init(host_task);
    return ESP_OK;
fail:
    vQueueDelete(s_updates);
    s_updates = NULL;
    return err;
}
bool gta_ble_read(gta_live_update_t *value)
{
    return s_updates && xQueueReceive(s_updates, value, 0) == pdTRUE;
}
