#include <string.h>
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
#include "view_motion.h"
#include "theme.h"


_Static_assert(BSP_LCD_W == 240 && BSP_LCD_H == 320,
               "Vice Grid layout targets the Passport portrait panel");

_Static_assert((int)GTA_MAP_W == (int)BSP_LCD_W && (int)GTA_MAP_H == (int)BSP_LCD_H,
               "Map geometry must match the full Passport panel");

enum { HUD_INSET = 8, HUD_W = GTA_MAP_W - 2 * HUD_INSET, TRACK_W = HUD_W - 16 };
LV_FONT_DECLARE(vice_grid_zh_14);
LV_FONT_DECLARE(vice_grid_zh_20);
LV_FONT_DECLARE(vice_grid_place_zh_14);
static const char *TAG = "vice_grid";
static gta_nav_t s_nav;
static QueueHandle_t s_input;
static lv_obj_t *s_zoom, *s_map, *s_badge, *s_step, *s_distance, *s_progress, *s_turn, *s_progress_fill;
static int64_t s_last_us;
static bool s_buttons_ok;
static bool s_link_mode, s_ble_ok, s_live_visible, s_live_roads;
static gta_live_update_t s_live;
static gta_motion_t s_motion;
static bool s_was_easing;
enum { MAP_TICK_MS = 50 };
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

/* Project once per map update, not once for every LVGL DMA strip. Draw all
 * casings first so a segment's cap cannot slice through the next inner stroke. */
typedef struct {
    lv_area_t card;
    char text[GTA_LIVE_NAME_BYTES+1];
} gta_scene_label_t;
typedef struct {
    gta_segment_t roads[GTA_STREET_COUNT];
    gta_segment_t route[GTA_LIVE_MAX_POINTS - 1];
    gta_segment_t district[5];
    gta_map_feature_t context[GTA_LIVE_MAX_FEATURES];
    uint8_t context_source[GTA_LIVE_MAX_FEATURES];
    gta_scene_label_t labels[GTA_LIVE_MAX_NAMES];
    bool district_on[5];
    gta_segment_t fork[2];
    gta_segment_t compass;
    gta_point_t turn_pin, finish_pin;
    uint8_t nroads, nroute, ncontext, nlabels;
    bool shown, live, show_turn, show_finish;
} gta_scene_t;
static gta_scene_t s_scene;

static bool boxes_touch(lv_area_t a, lv_area_t b)
{
    return a.x1<=b.x2 && a.x2>=b.x1 && a.y1<=b.y2 && a.y2>=b.y1;
}

/* The transport has already validated the byte string. This additionally
 * requires each glyph to be real; no missing-character squares on the map. */
static bool measure_place_label(const char *text, lv_point_t *size)
{
    if (!text || !text[0]) return false;
    const uint8_t *s=(const uint8_t *)text;
    for (unsigned i=0; s[i];) {
        const uint8_t b=s[i++];
        uint32_t cp=b;
        unsigned left=0;
        if (b>=0xF0U) { cp=b&7U; left=3; }
        else if (b>=0xE0U) { cp=b&15U; left=2; }
        else if (b>=0xC0U) { cp=b&31U; left=1; }
        while (left--) {
            if (!s[i]) return false;
            cp=(cp<<6)|(s[i++]&63U);
        }
        lv_font_glyph_dsc_t g;
        if (!lv_font_get_glyph_dsc(&vice_grid_place_zh_14,&g,cp,0) || g.is_placeholder) return false;
    }
    lv_text_get_size(size,text,&vice_grid_place_zh_14,0,0,256,LV_TEXT_FLAG_EXPAND);
    return size->x>=5 && size->x<=130 && size->y<=20;
}
static void prepare_named_labels(const gta_live_frame_t *f)
{
    for (unsigned i=0;i<s_scene.ncontext && s_scene.nlabels<GTA_LIVE_MAX_NAMES;++i) {
        const gta_map_feature_t *m=&s_scene.context[i];
        if (m->kind<=GTA_MAP_WATER) continue;
        const char *text=gta_live_name(f,s_scene.context_source[i]);
        lv_point_t size;
        if (!measure_place_label(text,&size)) continue;
        const gta_point_t p=m->p[0];
        const int w=size.x+9, h=size.y+4;
        const gta_point_t anchors[] = {
            {p.x+13,p.y-h/2}, {p.x-13-w,p.y-h/2},
            {p.x-w/2,p.y+14}, {p.x-w/2,p.y-h-13}
        };
        for (unsigned direction=0;direction<4;++direction) {
            const gta_point_t c=anchors[direction];
            const lv_area_t r={c.x,c.y,c.x+w-1,c.y+h-1};
            if (r.x1<10 || r.x2>GTA_MAP_W-11 || r.y1<106 || r.y2>GTA_MAP_H-47) continue;
            const lv_area_t rider={GTA_ANCHOR_X-11,GTA_ANCHOR_Y-13,GTA_ANCHOR_X+11,GTA_ANCHOR_Y+11};
            if (boxes_touch(r,rider)) continue;
            bool blocked=false;
            for (unsigned j=0;j<s_scene.nlabels && !blocked;++j)
                blocked=boxes_touch(r,s_scene.labels[j].card);
            for (unsigned j=0;j<s_scene.ncontext && !blocked;++j) {
                if (s_scene.context[j].kind<=GTA_MAP_WATER) continue;
                const gta_point_t q=s_scene.context[j].p[0];
                blocked=boxes_touch(r,(lv_area_t){q.x-11,q.y-10,q.x+11,q.y+11});
            }
            for (unsigned j=0;j<s_scene.nroute && !blocked;++j) {
                const gta_segment_t z=s_scene.route[j];
                blocked=boxes_touch(r,(lv_area_t){LV_MIN(z.a.x,z.b.x)-5,LV_MIN(z.a.y,z.b.y)-5,
                                                  LV_MAX(z.a.x,z.b.x)+5,LV_MAX(z.a.y,z.b.y)+5});
            }
            if (!blocked && s_scene.show_turn) {
                const gta_point_t q=s_scene.turn_pin;
                blocked=boxes_touch(r,(lv_area_t){q.x-8,q.y-8,q.x+8,q.y+8});
            }
            if (!blocked && s_scene.show_finish) {
                const gta_point_t q=s_scene.finish_pin;
                blocked=boxes_touch(r,(lv_area_t){q.x-6,q.y-12,q.x+13,q.y+6});
            }
            if (blocked) continue;
            gta_scene_label_t *label=&s_scene.labels[s_scene.nlabels++];
            label->card=r;
            memcpy(label->text,text,strlen(text)+1);
            break;
        }
    }
}

static void prepare_scene(gta_motion_view_t view)
{
    static const gta_segment_t banks[] = {
        {{-135, -170}, {-135, 245}}, {{-120, -105}, {-120, 45}},
        {{-104, -105}, {-104, 45}}, {{-87, -105}, {-87, 45}},
        {{-71, -105}, {-71, 45}},
    };
    memset(&s_scene, 0, sizeof s_scene);
    s_scene.live = s_link_mode;
    s_scene.shown = !s_link_mode || s_live_visible;
    if (!s_scene.shown) return;
    const unsigned zoom = s_nav.zoom;
    gta_point_t forward = {0, -1};
    if (s_link_mode) {
        const gta_live_frame_t *f = &s_live.frame;
        for (unsigned i = 0; i < f->context_count; ++i) {
            const gta_map_feature_t *feature = &f->context[i];
            const unsigned count = feature->kind <= GTA_MAP_WATER ? 3U : 1U;
            const int scale = gta_zoom_scale(zoom);
            gta_map_feature_t projected = {.kind = feature->kind};
            for (unsigned j = 0; j < count; ++j) {
                const gta_point_t p = gta_motion_transform(feature->p[j], view);
                projected.p[j] = (gta_point_t){GTA_ANCHOR_X+p.x*scale/100, GTA_ANCHOR_Y+p.y*scale/100};
            }
            const gta_point_t p = projected.p[0];
            if (count == 1U && (p.x < 14 || p.x > GTA_MAP_W-15 || p.y < 94 ||
                    p.y > GTA_MAP_H-54 || (p.x > GTA_ANCHOR_X-16 &&
                    p.x < GTA_ANCHOR_X+16 && p.y > GTA_ANCHOR_Y-16 && p.y < GTA_ANCHOR_Y+16))) continue;
            bool colliding = false;
            if (count == 1U) {
                for (unsigned j=0; j<s_scene.ncontext; ++j) {
                    if (s_scene.context[j].kind <= GTA_MAP_WATER) continue;
                    const gta_point_t q = s_scene.context[j].p[0];
                    if (p.x > q.x-24 && p.x < q.x+24 && p.y > q.y-23 && p.y < q.y+23) {
                        colliding = true;
                        break;
                    }
                }
            }
            if (!colliding) {
                s_scene.context_source[s_scene.ncontext]=(uint8_t)i;
                s_scene.context[s_scene.ncontext++]=projected;
            }
        }
        for (unsigned i = 0; i < f->road_count; ++i) {
            gta_segment_t p = {gta_motion_transform(f->roads[i].a, view), gta_motion_transform(f->roads[i].b, view)};
            if (gta_project_live(p, zoom, &s_scene.roads[s_scene.nroads])) ++s_scene.nroads;
        }
        if (f->count > 1) {
            gta_point_t p = gta_motion_transform(f->points[0], view);
            for (unsigned i = 1; i < f->count; ++i) {
                const gta_point_t q = gta_motion_transform(f->points[i], view);
                if (gta_project_live((gta_segment_t){p,q}, zoom, &s_scene.route[s_scene.nroute]))
                    ++s_scene.nroute;
                p = q;
            }
        }
        gta_point_t world, n = gta_motion_rotate((gta_point_t){0,-8}, view);
        s_scene.compass = (gta_segment_t){{218,104},{218+n.x,104+n.y}};
        s_scene.show_turn = gta_live_marker_world(f, false, &world) &&
                            gta_live_project_marker(gta_motion_transform(world, view), zoom, &s_scene.turn_pin);
        s_scene.show_finish = gta_live_marker_world(f, true, &world) &&
                              gta_live_project_marker(gta_motion_transform(world, view), zoom, &s_scene.finish_pin);
        prepare_named_labels(f);
    } else {
        const gta_snapshot_t shot = gta_snapshot(&s_nav);
        for (unsigned i = 0; i < sizeof banks / sizeof banks[0]; ++i)
            s_scene.district_on[i] = gta_project(banks[i], shot.player, zoom, &s_scene.district[i]);
        for (unsigned i = 0; i < GTA_STREET_COUNT; ++i) {
            if (gta_project(gta_streets[i], shot.player, zoom, &s_scene.roads[s_scene.nroads])) ++s_scene.nroads;
        }
        if (s_nav.mode != GTA_DONE) {
            for (unsigned i = shot.leg; i + 1 < GTA_ROUTE_COUNT; ++i) {
                gta_segment_t leg = {i == shot.leg ? shot.player : gta_route[i], gta_route[i+1]};
                if (gta_project(leg, shot.player, zoom, &s_scene.route[s_scene.nroute])) ++s_scene.nroute;
            }
            const gta_point_t a = gta_route[shot.leg], b = gta_route[shot.leg + 1];
            const int dx = b.x-a.x, dy = b.y-a.y;
            forward = (gta_point_t){(dx>0)-(dx<0), (dy>0)-(dy<0)};
        }
    }
    const gta_point_t tip = {GTA_ANCHOR_X + 9*forward.x, GTA_ANCHOR_Y + 9*forward.y};
    const gta_point_t tail = {GTA_ANCHOR_X - 5*forward.x, GTA_ANCHOR_Y - 5*forward.y};
    s_scene.fork[0] = (gta_segment_t){{tail.x + 6*forward.y, tail.y - 6*forward.x},tip};
    s_scene.fork[1] = (gta_segment_t){{tail.x - 6*forward.y, tail.y + 6*forward.x},tip};
}

static bool intersects(const lv_area_t *clip, lv_point_precise_t p, lv_point_precise_t q, int pad)
{
    return LV_MAX(p.x,q.x) + pad >= clip->x1 && LV_MIN(p.x,q.x) - pad <= clip->x2 &&
           LV_MAX(p.y,q.y) + pad >= clip->y1 && LV_MIN(p.y,q.y) - pad <= clip->y2;
}

static void strokes(lv_layer_t *layer, int x, int y, const gta_segment_t *segments, unsigned n,
                    unsigned outer, unsigned inner, int outer_width, int inner_width)
{
    /* A disconnected pair is separated explicitly. A joined pair retains the
     * exact same endpoint; neither the device nor the renderer invents links. */
    lv_point_precise_t points[3 * (GTA_LIVE_MAX_POINTS - 1)];
    _Static_assert((int)GTA_STREET_COUNT < (int)GTA_LIVE_MAX_POINTS, "stroke batch capacity");
    unsigned count = 0;
    for (unsigned i = 0; i < n; ++i) {
        const lv_point_precise_t a = {x + segments[i].a.x, y + segments[i].a.y};
        const lv_point_precise_t b = {x + segments[i].b.x, y + segments[i].b.y};
        if (!intersects(&layer->_clip_area, a, b, outer_width)) continue;
        if (!count) points[count++] = a;
        else if (points[count-1].x != a.x || points[count-1].y != a.y) {
            points[count++] = (lv_point_precise_t){LV_DRAW_LINE_POINT_NONE, LV_DRAW_LINE_POINT_NONE};
            points[count++] = a;
        }
        points[count++] = b;
    }
    if (!count) return;
    lv_draw_line_dsc_t style;
    lv_draw_line_dsc_init(&style);
    style.round_start = true;
    style.round_end = true;
    style.points = points;
    style.point_cnt = count;
    style.color = lv_color_hex(outer);
    style.width = outer_width;
    lv_draw_line(layer, &style);
    style.color = lv_color_hex(inner);
    style.width = inner_width;
    lv_draw_line(layer, &style);
}

static void draw_footprints(lv_layer_t *layer, int x, int y)
{
    static const unsigned fills[] = {VG_BUILDING, VG_AMENITY, VG_GREEN, VG_WATER};
    for (unsigned i=0; i<s_scene.ncontext; ++i) {
        const gta_map_feature_t *f = &s_scene.context[i];
        if (f->kind > GTA_MAP_WATER) continue;
        lv_area_t bounds = {x+f->p[0].x,y+f->p[0].y,x+f->p[0].x,y+f->p[0].y};
        lv_draw_triangle_dsc_t d;
        lv_draw_triangle_dsc_init(&d);
        for (unsigned j=0; j<3; ++j) {
            const int px=x+f->p[j].x, py=y+f->p[j].y;
            d.p[j]=(lv_point_precise_t){px,py};
            bounds.x1=LV_MIN(bounds.x1,px); bounds.x2=LV_MAX(bounds.x2,px);
            bounds.y1=LV_MIN(bounds.y1,py); bounds.y2=LV_MAX(bounds.y2,py);
        }
        if (!intersects(&layer->_clip_area,(lv_point_precise_t){bounds.x1,bounds.y1},
                        (lv_point_precise_t){bounds.x2,bounds.y2},0)) continue;
        d.color=lv_color_hex(fills[f->kind]);
        lv_draw_triangle(layer, &d);
    }
}

static void draw_landmarks(lv_layer_t *layer, int x, int y)
{
    static const char *const glyphs[] = {"校", "医", "站", "景", "区"};
    static const unsigned fills[] = {0x2D6868, 0x865471, 0x495E8C, 0x785140, 0x5B4D81};
    for (unsigned i=0; i<s_scene.ncontext; ++i) {
        const gta_map_feature_t *f = &s_scene.context[i];
        if (f->kind < GTA_MAP_SCHOOL || f->kind > GTA_MAP_DISTRICT) continue;
        const unsigned kind=f->kind-GTA_MAP_SCHOOL;
        const int cx=x+f->p[0].x, cy=y+f->p[0].y;
        const lv_area_t coin={cx-10,cy-9,cx+10,cy+10};
        if (!intersects(&layer->_clip_area,(lv_point_precise_t){coin.x1,coin.y1},
                        (lv_point_precise_t){coin.x2,coin.y2},0)) continue;
        lv_draw_rect_dsc_t marker;
        lv_draw_rect_dsc_init(&marker);
        marker.bg_color=lv_color_hex(fills[kind]);
        marker.bg_opa=LV_OPA_COVER;
        marker.radius=5;
        lv_draw_rect(layer,&marker,&coin);
        lv_draw_label_dsc_t label;
        lv_draw_label_dsc_init(&label);
        label.font=&vice_grid_zh_14;
        label.color=lv_color_hex(VG_CREAM);
        label.text=glyphs[kind];
        label.align=LV_TEXT_ALIGN_CENTER;
        const lv_area_t box={cx-8,cy-8,cx+8,cy+9};
        lv_draw_label(layer,&label,&box);
    }
}

static void draw_named_labels(lv_layer_t *layer, int x, int y)
{
    for (unsigned i=0;i<s_scene.nlabels;++i) {
        const gta_scene_label_t *label=&s_scene.labels[i];
        lv_area_t card=label->card;
        card.x1+=x; card.x2+=x; card.y1+=y; card.y2+=y;
        if (!intersects(&layer->_clip_area,(lv_point_precise_t){card.x1,card.y1},
                        (lv_point_precise_t){card.x2,card.y2},0)) continue;
        lv_draw_rect_dsc_t bg;
        lv_draw_rect_dsc_init(&bg);
        bg.bg_color=lv_color_hex(VG_PANEL); bg.bg_opa=LV_OPA_COVER; bg.radius=4;
        lv_draw_rect(layer,&bg,&card);
        lv_draw_label_dsc_t txt;
        lv_draw_label_dsc_init(&txt);
        txt.font=&vice_grid_place_zh_14;
        txt.color=lv_color_hex(VG_CREAM);
        txt.text=label->text;
        txt.align=LV_TEXT_ALIGN_CENTER;
        txt.text_local=1;
        const lv_area_t line={card.x1+3,card.y1+2,card.x2-3,card.y2-2};
        lv_draw_label(layer,&txt,&line);
    }
}

static void draw_map(lv_event_t *event)
{
    if (!s_scene.shown) return;
    lv_layer_t *layer = lv_event_get_layer(event);
    lv_area_t bounds;
    lv_obj_get_coords(s_map, &bounds);
    const int x = bounds.x1, y = bounds.y1;
    if (s_scene.live) {
        draw_footprints(layer,x,y);
    } else {
        for (unsigned i = 0; i < sizeof s_scene.district_on / sizeof s_scene.district_on[0]; ++i)
            if (s_scene.district_on[i]) line(layer,x,y,s_scene.district[i],i ? VG_GREEN : VG_WATER,17);
    }
    strokes(layer,x,y,s_scene.roads,s_scene.nroads,
            VG_ROAD_EDGE, VG_ROAD,
            s_scene.live ? 8 : 9, s_scene.live ? 4 : 5);
    if (s_scene.live) { draw_landmarks(layer,x,y); draw_named_labels(layer,x,y); }
    strokes(layer,x,y,s_scene.route,s_scene.nroute,VG_ROUTE_EDGE,VG_ROUTE,8,5);
    if (s_scene.show_turn) {
        const gta_point_t p = s_scene.turn_pin;
        gta_segment_t dot = {{p.x, p.y - 1}, {p.x, p.y + 1}};
        line(layer, x, y, dot, VG_INK, 12);
        line(layer, x, y, dot, VG_CORAL, 8);
        line(layer, x, y, dot, VG_CREAM, 3);
    }
    if (s_scene.show_finish) {
        const gta_point_t p = s_scene.finish_pin;
        line(layer, x, y, (gta_segment_t){{p.x, p.y+4},{p.x,p.y-9}}, VG_INK, 4);
        line(layer, x, y, (gta_segment_t){{p.x, p.y-8},{p.x+9,p.y-8}}, VG_MINT, 6);
    }
    if (s_scene.live) {
        line(layer,x,y,s_scene.compass,VG_TAG,7);
        line(layer,x,y,s_scene.compass,VG_MINT,3);
    }
    strokes(layer,x,y,s_scene.fork,2,VG_INK,VG_CREAM,6,3);
}

static void draw_turn(lv_event_t *event)
{
    lv_layer_t *layer = lv_event_get_layer(event);
    lv_area_t area;
    lv_obj_get_coords(s_turn, &area);
    if (s_link_mode && !s_live_visible) return;
    gta_turn_t turn = s_link_mode ? s_live.frame.turn : gta_snapshot(&s_nav).turn;
    if (turn == GTA_MAP_ONLY) return;
    const int x = area.x1, y = area.y1;
    if (turn == GTA_ARRIVE) {
        line(layer, x, y, (gta_segment_t){{11, 27}, {29, 9}}, VG_MINT, 5);
        line(layer, x, y, (gta_segment_t){{11, 27}, {4, 19}}, VG_MINT, 5);
        return;
    }
    if (turn == GTA_STRAIGHT) {
        line(layer, x, y, (gta_segment_t){{22, 30}, {22, 7}}, VG_MINT, 5);
        line(layer, x, y, (gta_segment_t){{13, 16}, {22, 7}}, VG_MINT, 4);
        line(layer, x, y, (gta_segment_t){{31, 16}, {22, 7}}, VG_MINT, 4);
        return;
    }
    int end = turn == GTA_RIGHT ? 37 : 4;
    int shoulder = turn == GTA_RIGHT ? end - 8 : end + 8;
    line(layer, x, y, (gta_segment_t){{21, 31}, {21, 13}}, VG_MINT, 5);
    line(layer, x, y, (gta_segment_t){{21, 13}, {end, 13}}, VG_MINT, 5);
    line(layer, x, y, (gta_segment_t){{shoulder, 5}, {end, 13}}, VG_MINT, 4);
    line(layer, x, y, (gta_segment_t){{shoulder, 21}, {end, 13}}, VG_MINT, 4);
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

static void refresh_hud(void)
{
    static bool muted;
    const bool new_muted = s_link_mode && !s_live_visible;
    if (muted != new_muted) {
        muted = new_muted;
        lv_obj_set_style_bg_color(s_map, lv_color_hex(muted ? VG_MAP_IDLE : VG_MAP), 0);
    }
    static const char *maneuvers[] = {"直行", "左转", "右转", "目的地", "复杂路口"};
    if (s_link_mode) {
        const gta_live_frame_t *f = &s_live.frame;
        set_progress(s_live_visible ? f->progress_pct : 0);
        lv_label_set_text(s_badge, !s_ble_ok ? "蓝牙异常" : s_live_visible ? "手机导航" : "手机待机");
        lv_label_set_text(s_step, s_live_visible ? maneuvers[f->turn] :
                          !s_ble_ok ? "蓝牙不可用" : !s_live.connected ? "请连接手机" :
                          s_live.valid ? "等待位置更新" : "等待导航路线");
        if (s_live_visible) {
            lv_label_set_text_fmt(s_distance, "%u 米", (unsigned)f->next_m);
            if (f->speed_kmh != 255 && f->remaining_m < 1000)
                lv_label_set_text_fmt(s_progress, "%u公里/时 %u米",
                                      (unsigned)f->speed_kmh, (unsigned)f->remaining_m);
            else if (f->speed_kmh != 255)
                lv_label_set_text_fmt(s_progress, "%u公里/时 %u.%u公里",
                                      (unsigned)f->speed_kmh, (unsigned)f->remaining_m / 1000,
                                      ((unsigned)f->remaining_m % 1000) / 100);
            else if (f->remaining_m >= 1000)
                lv_label_set_text_fmt(s_progress, "剩余 %u.%u 公里",
                                      (unsigned)f->remaining_m / 1000,
                                      ((unsigned)f->remaining_m % 1000) / 100);
            else lv_label_set_text_fmt(s_progress, "剩余 %u 米", (unsigned)f->remaining_m);
        } else {
            lv_label_set_text(s_distance, "--");
            lv_label_set_text(s_progress, "暂无导航路线");
        }
        lv_obj_invalidate(s_turn);
        return;
    }
    gta_snapshot_t shot = gta_snapshot(&s_nav);
    set_progress((605 - shot.remaining_m) * 100 / 605);
    lv_label_set_text(s_badge, s_nav.mode == GTA_DONE ? "模拟结束" :
                      s_nav.mode == GTA_PAUSED ? "模拟暂停" : "本机模拟");
    lv_label_set_text(s_step, s_nav.mode == GTA_DONE ? "已到达" : maneuvers[shot.turn]);
    if (s_nav.mode == GTA_DONE) lv_label_set_text(s_distance, "可重播");
    else lv_label_set_text_fmt(s_distance, "%u 米", (unsigned)shot.next_m);
    lv_label_set_text_fmt(s_progress, "剩余 %u 米", (unsigned)shot.remaining_m);
    lv_obj_invalidate(s_turn);
}

static void refresh_zoom(void)
{
    static unsigned displayed;
    const unsigned shown = s_nav.zoom + 1;
    if (displayed == shown) return;
    displayed = shown;
    lv_label_set_text_fmt(s_zoom, "缩放 %u/%u", shown, (unsigned)GTA_ZOOM_LEVELS);
}

/* The timer executes on the LVGL task. The ADC callback only posts to a queue. */
static void tick(lv_timer_t *timer)
{
    (void)timer;
    int64_t now = esp_timer_get_time();
    uint32_t elapsed_ms = (uint32_t)((now - s_last_us) / 1000);
    s_last_us = now;
    const gta_snapshot_t before = gta_snapshot(&s_nav);
    const gta_mode_t previous_mode = s_nav.mode;
    if (!s_link_mode) gta_advance(&s_nav, elapsed_ms);
    const gta_snapshot_t after = gta_snapshot(&s_nav);
    bool map_changed = !s_link_mode && (before.player.x != after.player.x ||
                         before.player.y != after.player.y || previous_mode != s_nav.mode);
    bool hud_changed = !s_link_mode && (before.remaining_m != after.remaining_m ||
                         before.turn != after.turn || previous_mode != s_nav.mode);
    gta_live_update_t incoming;
    if (gta_ble_read(&incoming)) {
        const bool new_frame = incoming.connected && incoming.valid &&
            (!s_live.connected || !s_live.valid || incoming.received != s_live.received ||
                incoming.frame.sequence != s_live.frame.sequence);
        if (new_frame) {
            const bool contiguous = s_live_visible && s_live.connected && s_live.valid;
            gta_motion_begin(&s_motion, contiguous ? &s_live.frame : NULL,
                             s_live.received, &incoming.frame, incoming.received);
        } else if (!incoming.connected || !incoming.valid) {
            s_motion = (gta_motion_t){0};
        }
        s_live = incoming;
        if (s_link_mode) { map_changed = true; hud_changed = true; }
    }
    const uint32_t live_now_ms = (uint32_t)(esp_timer_get_time() / 1000);
    const bool live = s_live.valid && s_live.connected &&
                      gta_live_fresh(s_live.received, live_now_ms);
    if (s_live_visible != live) {
        if (live) {
            ESP_LOGI(TAG, "Phone route visible");
        } else {
            const char *reason = !s_live.connected ? "BLE disconnected" :
                                 !s_live.valid ? "route cleared" : "frame timed out";
            ESP_LOGI(TAG, "Phone route hidden: %s", reason);
        }
        s_live_visible = live;
        if (s_link_mode) { map_changed = true; hud_changed = true; }
    }
    int input;
    while (xQueueReceive(s_input, &input, 0) == pdTRUE) {
        if (input == INPUT_SWITCH_MODE) {
            s_link_mode = !s_link_mode;
            ESP_LOGI(TAG, "Screen mode: %s", s_link_mode ? "PHONE" : "SIM");
        } else if (!s_link_mode || input == GTA_ZOOM_IN || input == GTA_ZOOM_OUT)
            gta_input(&s_nav, (gta_input_t)input);
        map_changed = true;
        hud_changed = true;
    }
    static bool visible_places;
    const bool has_places = s_link_mode && s_live_visible && s_live.frame.context_count != 0;
    if (has_places != visible_places) {
        visible_places = has_places;
        ESP_LOGI(TAG, "Visible map context: count=%u", has_places ? s_live.frame.context_count : 0U);
    }
    const unsigned visible_roads = s_link_mode && s_live_visible ? s_live.frame.road_count : 0;
    if (s_live_roads != (visible_roads != 0)) {
        s_live_roads = visible_roads != 0;
        ESP_LOGI(TAG, "Visible road context: segment_count=%u", visible_roads);
    }
    gta_motion_view_t view = {0};
    const bool easing = s_link_mode && s_live_visible && gta_motion_sample(&s_motion,live_now_ms,&view);
    // A final render reaches the latest confirmed pose even if interpolation
    // ends between timer ticks. Idle maps and HUD don't redraw at 20 Hz.
    if (map_changed || easing || s_was_easing) {
        prepare_scene(view);
        lv_obj_invalidate(s_map);
    }
    s_was_easing = easing;
    if (hud_changed) {
        refresh_zoom();
        refresh_hud();
    }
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

static void set_panel_border(lv_obj_t *obj)
{
    lv_obj_set_style_border_width(obj, 1, 0);
    lv_obj_set_style_border_color(obj, lv_color_hex(VG_PANEL_EDGE), 0);
    lv_obj_set_style_border_post(obj, true, 0);
}

static void draw_hud_trim(lv_event_t *event)
{
    lv_layer_t *layer = lv_event_get_layer(event);
    lv_area_t card;
    lv_obj_get_coords(lv_event_get_target_obj(event), &card);
    if (layer->_clip_area.y1 > card.y1+5 || layer->_clip_area.y2 < card.y1+2) return;
    /* The shorter inset cap makes a quiet Art Deco step, with the longer
     * ribbon one pixel above it. Leave the center clear for guidance. */
    const lv_area_t bands[] = {
        {card.x1+13, card.y1+2, card.x1+47, card.y1+2},
        {card.x1+13, card.y1+4, card.x1+35, card.y1+4},
        {card.x2-47, card.y1+2, card.x2-13, card.y1+2},
        {card.x2-35, card.y1+4, card.x2-13, card.y1+4},
    };
    const unsigned colors[] = {VG_MINT, VG_ROAD_EDGE, VG_ROUTE, VG_ROAD_EDGE};
    lv_draw_rect_dsc_t d;
    lv_draw_rect_dsc_init(&d);
    d.bg_opa = LV_OPA_COVER;
    for (unsigned i=0; i<sizeof bands/sizeof bands[0]; ++i) {
        d.bg_color = lv_color_hex(colors[i]);
        lv_draw_rect(layer, &d, &bands[i]);
    }
}

static void create_screen(void)
{
    lv_obj_t *scr = lv_obj_create(NULL);
    lv_obj_remove_style_all(scr);
    lv_obj_remove_flag(scr, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_style_bg_color(scr, lv_color_hex(VG_INK), 0);
    lv_obj_set_style_bg_opa(scr, LV_OPA_COVER, 0);
    /* Draw all roads on the portrait viewport: no circular mask or blank corners. */
    s_map = box(scr, 0, 0, GTA_MAP_W, GTA_MAP_H, VG_MAP, 0);
    lv_obj_add_event_cb(s_map, draw_map, LV_EVENT_DRAW_MAIN, NULL);

    lv_obj_t *card = box(scr, HUD_INSET, HUD_INSET, HUD_W, 52, VG_PANEL, 8);
    set_panel_border(card);
    lv_obj_add_event_cb(card, draw_hud_trim, LV_EVENT_DRAW_MAIN_END, NULL);
    s_turn = box(card, 8, 8, 43, 37, VG_PANEL, 0);
    lv_obj_set_style_bg_opa(s_turn, LV_OPA_TRANSP, 0);
    lv_obj_add_event_cb(s_turn, draw_turn, LV_EVENT_DRAW_MAIN, NULL);
    s_step = label(card, 58, 5, "", &vice_grid_zh_14, VG_MUTED_CREAM);
    s_distance = label(card, 58, 23, "", &vice_grid_zh_20, VG_CREAM);

    lv_obj_t *north = box(scr, GTA_MAP_W - 33, 69, 24, 22, VG_TAG, 5);
    set_panel_border(north);
    label(north, 5, 1, "北", &vice_grid_zh_14, VG_CREAM);

    lv_obj_t *zoom_tag = box(scr, HUD_INSET, 69, 62, 22, VG_TAG, 5);
    set_panel_border(zoom_tag);
    s_zoom = label(zoom_tag, 5, 1, "", &vice_grid_zh_14, VG_CREAM);
    refresh_zoom();

    lv_obj_t *footer = box(scr, HUD_INSET, GTA_MAP_H - 39, HUD_W, 31, VG_PANEL, 7);
    set_panel_border(footer);
    s_progress = label(footer, 8, 3, "", &vice_grid_zh_14, VG_CREAM);
    s_badge = label(footer, 155, 3, "", &vice_grid_zh_14, VG_MINT);
    lv_obj_t *track = box(footer, 8, 23, TRACK_W, 4, VG_TRACK, 2);
    s_progress_fill = box(track, 0, 0, 1, 4, VG_CORAL, 2);
    if (!s_buttons_ok) lv_obj_set_style_bg_color(card, lv_color_hex(VG_PANEL_WARN), 0);
    prepare_scene((gta_motion_view_t){0});
    refresh_hud();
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
    if (!lv_timer_create(tick, MAP_TICK_MS, NULL)) {
        s_nav.mode = GTA_PAUSED;
        refresh_hud();
        ESP_LOGE(TAG, "Replay timer allocation failed");
    }
    bsp_display_backlight(85);
    ESP_LOGI(TAG, "Screen ready; buttons=%s, radio=%s",
             s_buttons_ok ? "yes" : "no", s_ble_ok ? "yes" : "no");
    bsp_lvgl_unlock();
}
