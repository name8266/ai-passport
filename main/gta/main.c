#include "bsp_button.h"
#include "bsp_display.h"
#include "bsp_pins.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "lvgl.h"
#include "nav_model.h"
#include "live_ble.h"


_Static_assert(BSP_LCD_W == 240 && BSP_LCD_H == 320,
               "Vice Grid layout targets the Passport portrait panel");

_Static_assert((int)GTA_MAP_W == (int)BSP_LCD_W && (int)GTA_MAP_H == (int)BSP_LCD_H,
               "Map geometry must match the full Passport panel");

enum { HUD_INSET = 8, HUD_W = GTA_MAP_W - 2 * HUD_INSET, TRACK_W = HUD_W - 16 };
static const char *TAG = "vice_grid";
static gta_nav_t s_nav;
static QueueHandle_t s_input;
static lv_obj_t *s_map, *s_badge, *s_step, *s_distance, *s_progress, *s_turn, *s_progress_fill;
static int64_t s_last_us;
static bool s_buttons_ok;
static bool s_link_mode, s_ble_ok, s_live_visible;
static gta_live_update_t s_live;
#define INPUT_SWITCH_MODE 8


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

static void render_district(lv_layer_t *layer, int x, int y, gta_point_t camera)
{
    const gta_segment_t banks[] = {
        {{-135, -170}, {-135, 245}}, {{-120, -105}, {-120, 45}},
        {{-104, -105}, {-104, 45}}, {{-87, -105}, {-87, 45}},
        {{-71, -105}, {-71, 45}},
    };
    gta_segment_t v;
    for (unsigned i = 0; i < sizeof(banks) / sizeof(banks[0]); ++i) {
        if (gta_project(banks[i], camera, s_nav.zoom, &v))
            line(layer, x, y, v, i == 0 ? 0x59CCDF : 0xA0D791,
                       17);
    }
}

static void draw_map(lv_event_t *event)
{
    lv_layer_t *layer = lv_event_get_layer(event);
    lv_area_t bounds;
    lv_obj_get_coords(s_map, &bounds);
    int x = bounds.x1, y = bounds.y1;
    gta_segment_t seg;
    if (s_link_mode) {
        if (!s_live_visible) return;
        const gta_live_frame_t *f = &s_live.frame;
        const gta_live_view_t view = gta_live_heading(f->course_deg);
        for (unsigned j = 0; j < f->road_count; ++j) {
            if (gta_project_live((gta_segment_t){gta_live_rotate(f->roads[j].a, view),
                                                    gta_live_rotate(f->roads[j].b, view)}, s_nav.zoom, &seg)) {
                line(layer, x, y, seg, 0xB5A4BF, 8);
                line(layer, x, y, seg, 0x51435E, 4);
            }
        }
        for (unsigned j = 0; j + 1 < f->count; ++j) {
            if (gta_project_live((gta_segment_t){gta_live_rotate(f->points[j], view),
                                                    gta_live_rotate(f->points[j + 1], view)}, s_nav.zoom, &seg)) {
                line(layer, x, y, seg, 0x36203F, 8);
                line(layer, x, y, seg, 0xE23BE5, 5);
            }
        }
        gta_point_t pin;
        if (gta_live_marker(f, s_nav.zoom, false, &pin)) {
            gta_segment_t dot = {{pin.x, (int16_t)(pin.y - 1)}, {pin.x, (int16_t)(pin.y + 1)}};
            line(layer, x, y, dot, 0x30213C, 12);
            line(layer, x, y, dot, 0xFFD162, 8);
            line(layer, x, y, dot, 0xFFFFFF, 3);
        }
        if (gta_live_marker(f, s_nav.zoom, true, &pin)) {
            gta_segment_t stem = {{pin.x, (int16_t)(pin.y + 4)}, {pin.x, (int16_t)(pin.y - 9)}};
            gta_segment_t flag = {{pin.x, (int16_t)(pin.y - 8)}, {(int16_t)(pin.x + 9), (int16_t)(pin.y - 8)}};
            line(layer, x, y, stem, 0x30213C, 4);
            line(layer, x, y, flag, 0x6FE7E2, 6);
        }
        /* The rider stays upright. The small arrow beneath N rotates to show map north. */
        gta_point_t n = gta_live_rotate((gta_point_t){0,-8}, view);
        gta_segment_t compass = {{218,104},{(int16_t)(218+n.x),(int16_t)(104+n.y)}};
        line(layer,x,y,compass,0x30263D,7);
        line(layer,x,y,compass,0x6FE7E2,3);
        gta_point_t c = {GTA_ANCHOR_X, GTA_ANCHOR_Y};
        gta_segment_t fork[] = {
            {{(int16_t)(c.x-6),(int16_t)(c.y+5)},{c.x,(int16_t)(c.y-10)}},
            {{(int16_t)(c.x+6),(int16_t)(c.y+5)},{c.x,(int16_t)(c.y-10)}}
        };
        for (unsigned i=0; i<2; ++i) line(layer,x,y,fork[i],0x2A1E3B,6);
        for (unsigned i=0; i<2; ++i) line(layer,x,y,fork[i],0xF5FAFF,3);
        return; /* Never draw synthetic roads in phone mode. */
    }
    gta_snapshot_t shot = gta_snapshot(&s_nav);
    render_district(layer, x, y, shot.player);
    for (size_t i = 0; i < GTA_STREET_COUNT; ++i) {
        if (gta_project(gta_streets[i], shot.player, s_nav.zoom, &seg)) {
            line(layer, x, y, seg, 0x877599, 9);
            line(layer, x, y, seg, 0x40324D, 5);
        }
    }
    if (s_nav.mode != GTA_DONE) {
        /* The first visible leg starts at the current position, not behind the rider. */
        for (size_t j = shot.leg; j + 1 < GTA_ROUTE_COUNT; ++j) {
            gta_segment_t leg = {j == shot.leg ? shot.player : gta_route[j], gta_route[j + 1]};
            if (gta_project(leg, shot.player, s_nav.zoom, &seg)) {
                line(layer, x, y, seg, 0x36203F, 8);
                line(layer, x, y, seg, 0xE23BE5, 5);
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
    line(layer, x, y, (gta_segment_t){flank_a, tip}, 0x2A1E3B, 6);
    line(layer, x, y, (gta_segment_t){flank_b, tip}, 0x2A1E3B, 6);
    line(layer, x, y, (gta_segment_t){flank_a, tip}, 0xF5FAFF, 3);
    line(layer, x, y, (gta_segment_t){flank_b, tip}, 0xF5FAFF, 3);
}

static void draw_turn(lv_event_t *event)
{
    lv_layer_t *layer = lv_event_get_layer(event);
    lv_area_t area;
    lv_obj_get_coords(s_turn, &area);
    if (s_link_mode && !s_live_visible) return;
    gta_turn_t turn = s_link_mode ? s_live.frame.turn : gta_snapshot(&s_nav).turn;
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

static void set_progress(unsigned percent)
{
    if (percent == 0) {
        lv_obj_add_flag(s_progress_fill, LV_OBJ_FLAG_HIDDEN);
    } else {
        lv_obj_set_width(s_progress_fill, (TRACK_W * percent + 99U) / 100U);
        lv_obj_remove_flag(s_progress_fill, LV_OBJ_FLAG_HIDDEN);
    }
}

static void refresh(void)
{
    static const char *maneuvers[] = {"STRAIGHT", "TURN LEFT", "TURN RIGHT", "FINISH"};
    if (s_link_mode) {
        const gta_live_frame_t *f = &s_live.frame;
        lv_obj_set_style_bg_color(s_map, lv_color_hex(s_live_visible ? 0xE5D3EE : 0x2C263D), 0);
        set_progress(s_live_visible ? f->progress_pct : 0);
        lv_label_set_text(s_badge, !s_ble_ok ? "BLE OFF" : s_live_visible ? "LIVE / GPS" : "PHONE");
        lv_label_set_text(s_step, s_live_visible ? maneuvers[f->turn] :
                          s_live.connected ? "WAIT / OLD GPS" : "CONNECT PHONE");
        if (s_live_visible) {
            lv_label_set_text_fmt(s_distance, "%u m", (unsigned)f->next_m);
            if (f->speed_kmh != 255 && f->remaining_m < 1000)
                lv_label_set_text_fmt(s_progress, "%u km/h  %u m",
                                      (unsigned)f->speed_kmh, (unsigned)f->remaining_m);
            else if (f->speed_kmh != 255)
                lv_label_set_text_fmt(s_progress, "%u km/h  %u.%u km",
                                      (unsigned)f->speed_kmh, (unsigned)f->remaining_m / 1000,
                                      ((unsigned)f->remaining_m % 1000) / 100);
            else lv_label_set_text_fmt(s_progress, "LEFT %u m", (unsigned)f->remaining_m);
        } else {
            lv_label_set_text(s_distance, "--");
            lv_label_set_text(s_progress, "NO LIVE ROUTE");
        }
        lv_obj_invalidate(s_map);
        lv_obj_invalidate(s_turn);
        return;
    }
    gta_snapshot_t shot = gta_snapshot(&s_nav);
    lv_obj_set_style_bg_color(s_map, lv_color_hex(0xE5D3EE), 0);
    set_progress((605 - shot.remaining_m) * 100 / 605);
    lv_label_set_text(s_badge, s_nav.mode == GTA_DONE ? "SIM / END" :
                      s_nav.mode == GTA_PAUSED ? "SIM / HOLD" : "SIM / LIVE");
    lv_label_set_text(s_step, s_nav.mode == GTA_DONE ? "ARRIVED" : maneuvers[shot.turn]);
    if (s_nav.mode == GTA_DONE) lv_label_set_text(s_distance, "REPLAY");
    else lv_label_set_text_fmt(s_distance, "%u m", (unsigned)shot.next_m);
    lv_label_set_text_fmt(s_progress, "%u m  /  Z%u",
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
    if (!s_link_mode) gta_advance(&s_nav, elapsed_ms);
    bool changed = before != s_nav.progress_cm;
    gta_live_update_t incoming;
    if (gta_ble_read(&incoming)) {
        s_live = incoming;
        if (s_link_mode) changed = true;
    }
    const bool live = s_live.valid && s_live.connected &&
                      gta_live_fresh(s_live.received, (uint32_t)(now / 1000));
    if (s_live_visible != live) {
        ESP_LOGI(TAG, "%s", live ? "Phone route visible" : "Phone route cleared or stale");
        s_live_visible = live;
        if (s_link_mode) changed = true;
    }
    int input;
    while (xQueueReceive(s_input, &input, 0) == pdTRUE) {
        if (input == INPUT_SWITCH_MODE) {
            s_link_mode = !s_link_mode;
            ESP_LOGI(TAG, "Screen mode: %s", s_link_mode ? "PHONE" : "SIM");
        } else if (!s_link_mode || input == GTA_ZOOM_IN || input == GTA_ZOOM_OUT)
            gta_input(&s_nav, (gta_input_t)input);
        changed = true;
    }
    if (changed) refresh();
}

static void handle_key(bsp_btn_t key, bsp_btn_ev_t event, void *ctx)
{
    (void)ctx;
    int input;
    if (event == BSP_BTN_CLICK) {
        if (key == BSP_BTN_UP) input = GTA_ZOOM_IN;
        else if (key == BSP_BTN_DOWN) input = GTA_ZOOM_OUT;
        else if (key == BSP_BTN_OK) input = GTA_TOGGLE;
        else return;
    } else if (key == BSP_BTN_UP && event == BSP_BTN_LONG) {
        input = INPUT_SWITCH_MODE;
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
    /* Draw all roads on the portrait viewport: no circular mask or blank corners. */
    s_map = box(scr, 0, 0, GTA_MAP_W, GTA_MAP_H, 0xE5D3EE, 0);
    lv_obj_add_event_cb(s_map, draw_map, LV_EVENT_DRAW_MAIN, NULL);

    lv_obj_t *card = box(scr, HUD_INSET, HUD_INSET, HUD_W, 52, 0x221A32, 8);
    s_turn = box(card, 8, 8, 43, 37, 0x221A32, 0);
    lv_obj_set_style_bg_opa(s_turn, LV_OPA_TRANSP, 0);
    lv_obj_add_event_cb(s_turn, draw_turn, LV_EVENT_DRAW_MAIN, NULL);
    s_step = label(card, 58, 5, "", &lv_font_montserrat_14, 0xDDCBE8);
    s_distance = label(card, 58, 23, "", &lv_font_montserrat_20, 0xFFFFFF);

    lv_obj_t *north = box(scr, GTA_MAP_W - 33, 69, 24, 22, 0x30263D, 5);
    label(north, 6, 3, "N", &lv_font_montserrat_14, 0xFFFFFF);

    lv_obj_t *footer = box(scr, HUD_INSET, GTA_MAP_H - 39, HUD_W, 31, 0x221A32, 7);
    s_progress = label(footer, 8, 3, "", &lv_font_montserrat_14, 0xF9EAFF);
    s_badge = label(footer, 141, 3, "", &lv_font_montserrat_14, 0x6FE7E2);
    lv_obj_t *track = box(footer, 8, 23, TRACK_W, 4, 0x584463, 2);
    s_progress_fill = box(track, 0, 0, 1, 4, 0xFFC15A, 2);
    if (!s_buttons_ok) lv_obj_set_style_bg_color(card, lv_color_hex(0x592B3E), 0);
    refresh();
    lv_screen_load(scr);
}

void app_main(void)
{
    ESP_LOGI(TAG, "Vice Grid replay and phone preview");
    if (bsp_display_init() != ESP_OK || !bsp_lvgl_init()) {
        ESP_LOGE(TAG, "Passport display initialization failed");
        return;
    }
    s_input = xQueueCreate(12, sizeof(int));
    if (!s_input) {
        ESP_LOGE(TAG, "Input queue allocation failed");
        return;
    }
    s_buttons_ok = bsp_button_init(handle_key, NULL) == ESP_OK;
    if (!s_buttons_ok) ESP_LOGW(TAG, "Buttons unavailable; running the replay without controls");
    s_ble_ok = gta_ble_start() == ESP_OK;
    if (!s_ble_ok) ESP_LOGW(TAG, "BLE unavailable; offline replay still works");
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
    ESP_LOGI(TAG, "Screen ready; buttons=%s, radio=%s",
             s_buttons_ok ? "yes" : "no", s_ble_ok ? "yes" : "no");
    bsp_lvgl_unlock();
}
