#pragma once
#include "esp_err.h"
#include "live_protocol.h"

typedef struct {
    gta_live_frame_t frame;
    uint32_t received;
    bool valid;
    bool connected;
} gta_live_update_t;

/* Called once at boot. Readouts are snapshots; never access LVGL in callbacks. */
esp_err_t gta_ble_start(void);
bool gta_ble_read(gta_live_update_t *value);
