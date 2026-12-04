#include "bsp_button.h"
#include "bsp_display.h"
#include "bsp_pins.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "lvgl.h"
#include "nav_model.h"


_Static_assert(BSP_LCD_W == 240 && BSP_LCD_H == 320,
               "Vice Grid layout targets the Passport portrait panel");

static const char *TAG = "vice_grid";
static gta_nav_t s_nav;
static QueueHandle_t s_input;
static lv_obj_t *s_map, *s_badge, *s_step, *s_distance, *s_progress, *s_turn;
static int64_t s_last_us;
static bool s_buttons_ok;

static lv_obj_t *box(lv_obj_t *parent, int x, int y, int w, int h,
                     unsigned color, int radius)
{
    lv_obj_t *obj = lv_obj_create(parent);
    lv_obj_remove_style_all(obj);
    lv_obj_remove_flag(obj, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_pos(obj, x, y);
    lv_obj_set_size(obj, w, h);
    lv_obj_set_style_radius(obj, radius, 0);
    lv_obj_set_style_bg_color(obj, lv_color_hex(color), 0);
    lv_obj_set_style_bg_opa(obj, LV_OPA_COVER, 0);
    return obj;
}

static lv_obj_t *label(lv_obj_t *parent, int x, int y, const char *text,
                       const lv_font_t *font, unsigned color)
{
    lv_obj_t *obj = lv_label_create(parent);
    lv_obj_set_pos(obj, x, y);
    lv_obj_set_style_text_color(obj, lv_color_hex(color), 0);
    lv_obj_set_style_text_font(obj, font, 0);
    lv_label_set_text(obj, text);
    return obj;
}

static void line(lv_layer_t *layer, int x, int y, gta_segment_t seg, unsigned color, int width)
{
    lv_draw_line_dsc_t style;
    lv_draw_line_dsc_init(&style);
    style.color = lv_color_hex(color);
    style.width = width;
    style.round_start = true;
    style.round_end = true;
    style.p1.x = x + seg.a.x;
    style.p1.y = y + seg.a.y;
    style.p2.x = x + seg.b.x;
    style.p2.y = y + seg.b.y;
    lv_draw_line(layer, &style);
}

static void draw_map(lv_event_t *event)
{
    lv_layer_t *layer = lv_event_get_layer(event);
    lv_area_t bounds;
    lv_obj_get_coords(s_map, &bounds);
    int x = bounds.x1, y = bounds.y1;
    gta_snapshot_t shot = gta_snapshot(&s_nav);
    gta_segment_t seg;
    for (size_t i = 0; i < GTA_STREET_COUNT; ++i) {
        if (gta_project(gta_streets[i], shot.player, s_nav.zoom, &seg)) {
            line(layer, x, y, seg, 0x222C3D, 6);
            line(layer, x, y, seg, 0x526176, 2);
        }
    }
    if (s_nav.mode != GTA_DONE) {
        /* The first visible leg starts at the current position, not behind the rider. */
        for (size_t j = shot.leg; j + 1 < GTA_ROUTE_COUNT; ++j) {
            gta_segment_t leg = {j == shot.leg ? shot.player : gta_route[j], gta_route[j + 1]};
            if (gta_project(leg, shot.player, s_nav.zoom, &seg)) {
                line(layer, x, y, seg, 0x542383, 8);
                line(layer, x, y, seg, 0xE877FF, 4);
            }
        }
    }
    gta_point_t c = {GTA_ANCHOR_X, GTA_ANCHOR_Y};
    /* Short white chevron, oriented along the current leg. */
    gta_point_t forward = {0, -1};
    if (s_nav.mode != GTA_DONE) {
        gta_point_t a = gta_route[shot.leg], b = gta_route[shot.leg + 1];
        int dx = b.x - a.x, dy = b.y - a.y;
        forward = (gta_point_t){(dx > 0) - (dx < 0), (dy > 0) - (dy < 0)};
    }
    gta_point_t tip = {c.x + 9 * forward.x, c.y + 9 * forward.y};
    gta_point_t rear = {c.x - 5 * forward.x, c.y - 5 * forward.y};
    gta_point_t flank_a = {rear.x + 6 * forward.y, rear.y - 6 * forward.x};
    gta_point_t flank_b = {rear.x - 6 * forward.y, rear.y + 6 * forward.x};
    line(layer, x, y, (gta_segment_t){flank_a, tip}, 0xF5FAFF, 3);
    line(layer, x, y, (gta_segment_t){flank_b, tip}, 0xF5FAFF, 3);
}

static void draw_turn(lv_event_t *event)
{
    lv_layer_t *layer = lv_event_get_layer(event);
    lv_area_t area;
    lv_obj_get_coords(s_turn, &area);
    gta_turn_t turn = gta_snapshot(&s_nav).turn;
    const int x = area.x1, y = area.y1;
    if (turn == GTA_ARRIVE) {
        line(layer, x, y, (gta_segment_t){{11, 27}, {29, 9}}, 0x6FE7E2, 5);
        line(layer, x, y, (gta_segment_t){{11, 27}, {4, 19}}, 0x6FE7E2, 5);
        return;
    }
    if (turn == GTA_STRAIGHT) {
        line(layer, x, y, (gta_segment_t){{22, 30}, {22, 7}}, 0x6FE7E2, 5);
        line(layer, x, y, (gta_segment_t){{13, 16}, {22, 7}}, 0x6FE7E2, 4);
        line(layer, x, y, (gta_segment_t){{31, 16}, {22, 7}}, 0x6FE7E2, 4);
        return;
    }
    int end = turn == GTA_RIGHT ? 37 : 4;
    int shoulder = turn == GTA_RIGHT ? end - 8 : end + 8;
    line(layer, x, y, (gta_segment_t){{21, 31}, {21, 13}}, 0x6FE7E2, 5);
    line(layer, x, y, (gta_segment_t){{21, 13}, {end, 13}}, 0x6FE7E2, 5);
    line(layer, x, y, (gta_segment_t){{shoulder, 5}, {end, 13}}, 0x6FE7E2, 4);
    line(layer, x, y, (gta_segment_t){{shoulder, 21}, {end, 13}}, 0x6FE7E2, 4);
}

static void refresh(void)
{
    static const char *maneuvers[] = {"STRAIGHT", "TURN LEFT", "TURN RIGHT", "FINISH"};
    gta_snapshot_t shot = gta_snapshot(&s_nav);
    lv_label_set_text(s_badge, s_nav.mode == GTA_DONE ? "SIM / END" :
                      s_nav.mode == GTA_PAUSED ? "SIM / HOLD" : "SIM / LIVE");
    lv_label_set_text(s_step, s_nav.mode == GTA_DONE ? "ARRIVED" : maneuvers[shot.turn]);
    if (s_nav.mode == GTA_DONE) lv_label_set_text(s_distance, "REPLAY");
    else lv_label_set_text_fmt(s_distance, "%u m", (unsigned)shot.next_m);
    lv_label_set_text_fmt(s_progress, "ROUTE %u m  /  Z%u",
                          (unsigned)shot.remaining_m, (unsigned)s_nav.zoom + 1);
    lv_obj_invalidate(s_map);
    lv_obj_invalidate(s_turn);
}

/* The timer executes on the LVGL task. The ADC callback only posts to a queue. */
static void tick(lv_timer_t *timer)
{
    (void)timer;
    int64_t now = esp_timer_get_time();
    uint32_t elapsed_ms = (uint32_t)((now - s_last_us) / 1000);
    s_last_us = now;
    uint32_t before = s_nav.progress_cm;
    gta_advance(&s_nav, elapsed_ms);
    bool changed = before != s_nav.progress_cm;
    gta_input_t input;
    while (xQueueReceive(s_input, &input, 0) == pdTRUE) {
        gta_input(&s_nav, input);
        changed = true;
    }
    if (changed) refresh();
}

static void handle_key(bsp_btn_t key, bsp_btn_ev_t event, void *ctx)
{
    (void)ctx;
    gta_input_t input;
    if (event == BSP_BTN_CLICK) {
        if (key == BSP_BTN_UP) input = GTA_ZOOM_IN;
        else if (key == BSP_BTN_DOWN) input = GTA_ZOOM_OUT;
        else if (key == BSP_BTN_OK) input = GTA_TOGGLE;
        else return;
    } else if (key == BSP_BTN_OK && event == BSP_BTN_LONG) {
        input = GTA_RESTART;
    } else {
        return;
    }
    (void)xQueueSend(s_input, &input, 0);
}

static void create_screen(void)
{
    lv_obj_t *scr = lv_obj_create(NULL);
    lv_obj_remove_style_all(scr);
    lv_obj_remove_flag(scr, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_style_bg_color(scr, lv_color_hex(0x0B101A), 0);
    lv_obj_set_style_bg_opa(scr, LV_OPA_COVER, 0);
    label(scr, 15, 16, "VICE GRID", &lv_font_montserrat_20, 0xF4F7FD);
    s_badge = label(scr, 142, 19, "", &lv_font_montserrat_14, 0x6FE7E2);
    s_map = box(scr, 12, 47, GTA_MAP_W, GTA_MAP_H, 0x171D2C, 8);
    lv_obj_add_event_cb(s_map, draw_map, LV_EVENT_DRAW_MAIN, NULL);
    label(s_map, 9, 8, "N", &lv_font_montserrat_14, 0xA6B4D1);
    s_progress = label(s_map, 9, 162, "", &lv_font_montserrat_14, 0xB4BCDA);
    lv_obj_set_style_bg_color(s_progress, lv_color_hex(0x171D2C), 0);
    lv_obj_set_style_bg_opa(s_progress, LV_OPA_COVER, 0);
    lv_obj_t *card = box(scr, 12, 241, 216, 55, 0x192333, 8);
    s_turn = box(card, 12, 10, 43, 37, 0x192333, 0);
    lv_obj_add_event_cb(s_turn, draw_turn, LV_EVENT_DRAW_MAIN, NULL);
    s_step = label(card, 63, 6, "", &lv_font_montserrat_14, 0xACB8D2);
    s_distance = label(card, 63, 25, "", &lv_font_montserrat_20, 0xFFFFFF);
    label(scr, 27, 301, s_buttons_ok ? "+/- ZOOM   OK PAUSE" : "BUTTONS OFFLINE",
          &lv_font_montserrat_14, 0xA6B4D1);
    refresh();
    lv_screen_load(scr);
}

void app_main(void)
{
    ESP_LOGI(TAG, "Vice Grid offline replay; no phone or radios");
    if (bsp_display_init() != ESP_OK || !bsp_lvgl_init()) {
        ESP_LOGE(TAG, "Passport display initialization failed");
        return;
    }
    s_input = xQueueCreate(12, sizeof(gta_input_t));
    if (!s_input) {
        ESP_LOGE(TAG, "Input queue allocation failed");
        return;
    }
    s_buttons_ok = bsp_button_init(handle_key, NULL) == ESP_OK;
    if (!s_buttons_ok) ESP_LOGW(TAG, "Buttons unavailable; running the replay without controls");
    if (!bsp_lvgl_lock(1000)) {
        ESP_LOGE(TAG, "Could not acquire the LVGL lock");
        return;
    }
    gta_init(&s_nav);
    create_screen();
    s_last_us = esp_timer_get_time();
    if (!lv_timer_create(tick, 250, NULL)) {
        s_nav.mode = GTA_PAUSED;
        refresh();
        ESP_LOGE(TAG, "Replay timer allocation failed");
    }
    bsp_display_backlight(85);
    bsp_lvgl_unlock();
}
