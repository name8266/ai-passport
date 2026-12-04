#include "nav_model.h"

/* All locations are synthetic, expressed in meters. The course stays on axis-aligned
 * streets so the replay clock, position, and maneuver distance share one metric. */
const gta_point_t gta_route[GTA_ROUTE_COUNT] = {
    {0, 210}, {0, 60}, {100, 60}, {100, -25}, {-20, -25}, {-20, -100}, {55, -100},
};
const gta_segment_t gta_streets[GTA_STREET_COUNT] = {
    {{-145, 155}, {145, 155}}, {{-145, 105}, {150, 105}},
    {{-160, 60}, {170, 60}}, {{-170, 20}, {175, 20}},
    {{-170, -25}, {175, -25}}, {{-160, -65}, {160, -65}},
    {{-145, -100}, {140, -100}}, {{-130, -140}, {130, -140}},
    {{-108, -155}, {-108, 175}}, {{-62, -170}, {-62, 196}},
    {{-20, -182}, {-20, 60}}, {{0, 60}, {0, 245}},
    {{55, -166}, {55, 200}}, {{100, -152}, {100, 195}},
    {{145, -81}, {145, 155}},
};

static unsigned magnitude(int x) { return (unsigned)(x < 0 ? -x : x); }
static unsigned seg_m(size_t i)
{
    return magnitude(gta_route[i + 1].x - gta_route[i].x)
         + magnitude(gta_route[i + 1].y - gta_route[i].y);
}
static uint32_t total_cm(void)
{
    uint32_t cm = 0;
    for (size_t i = 0; i + 1 < GTA_ROUTE_COUNT; ++i) cm += seg_m(i) * 100U;
    return cm;
}
void gta_init(gta_nav_t *nav) { *nav = (gta_nav_t){.mode = GTA_RUNNING, .zoom = 1}; }
void gta_advance(gta_nav_t *nav, uint32_t elapsed_ms)
{
    if (nav->mode != GTA_RUNNING) return;
    /* 36 simulated km/h = exactly 1 cm/ms. Saturate before adding. */
    uint32_t remaining = total_cm() - nav->progress_cm;
    if (elapsed_ms >= remaining) {
        nav->progress_cm += remaining;
        nav->mode = GTA_DONE;
    } else {
        nav->progress_cm += elapsed_ms;
    }
}
void gta_input(gta_nav_t *nav, gta_input_t input)
{
    switch (input) {
    case GTA_ZOOM_IN: if (nav->zoom < 2) ++nav->zoom; break;
    case GTA_ZOOM_OUT: if (nav->zoom > 0) --nav->zoom; break;
    case GTA_TOGGLE:
        if (nav->mode == GTA_DONE) nav->progress_cm = 0;
        nav->mode = nav->mode == GTA_RUNNING ? GTA_PAUSED : GTA_RUNNING;
        break;
    case GTA_RESTART: nav->progress_cm = 0; nav->mode = GTA_RUNNING; break;
    }
}
gta_snapshot_t gta_snapshot(const gta_nav_t *nav)
{
    uint32_t local = nav->progress_cm;
    for (size_t i = 0; i + 1 < GTA_ROUTE_COUNT; ++i) {
        uint32_t length = seg_m(i) * 100U;
        if (local >= length) { local -= length; continue; }
        gta_point_t a = gta_route[i], b = gta_route[i + 1];
        int dx = b.x - a.x, dy = b.y - a.y;
        gta_turn_t turn = GTA_ARRIVE;
        if (i + 2 < GTA_ROUTE_COUNT) {
            gta_point_t c = gta_route[i + 2];
            int cross = dx * (c.y - b.y) - dy * (c.x - b.x);
            turn = cross > 0 ? GTA_RIGHT : cross < 0 ? GTA_LEFT : GTA_STRAIGHT;
        }
        return (gta_snapshot_t){
            .player = {a.x + dx * (int)local / (int)length, a.y + dy * (int)local / (int)length},
            .next_m = (uint16_t)((length - local + 99U) / 100U),
            .remaining_m = (uint16_t)((total_cm() - nav->progress_cm + 99U) / 100U),
            .leg = (uint8_t)i,
            .turn = turn,
        };
    }
    return (gta_snapshot_t){.player = gta_route[GTA_ROUTE_COUNT - 1], .leg = GTA_ROUTE_COUNT - 1, .turn = GTA_ARRIVE};
}
bool gta_project(gta_segment_t world, gta_point_t camera, unsigned zoom, gta_segment_t *result)
{
    static const int percent[] = {65, 95, 135};
    const int s = percent[zoom < 3 ? zoom : 2];
    int ax = GTA_ANCHOR_X + (world.a.x - camera.x) * s / 100;
    int ay = GTA_ANCHOR_Y + (world.a.y - camera.y) * s / 100;
    int bx = GTA_ANCHOR_X + (world.b.x - camera.x) * s / 100;
    int by = GTA_ANCHOR_Y + (world.b.y - camera.y) * s / 100;
    const int left = 3, top = 3, right = GTA_MAP_W - 4, bottom = GTA_MAP_H - 4;

    /* The authored route and streets are axis-aligned: clipping doesn't bend them. */
    if (ax == bx) {
        if (ax < left || ax > right || (ay < top && by < top) || (ay > bottom && by > bottom)) return false;
        if (ay < top) ay = top;
        if (ay > bottom) ay = bottom;
        if (by < top) by = top;
        if (by > bottom) by = bottom;
    } else if (ay == by) {
        if (ay < top || ay > bottom || (ax < left && bx < left) || (ax > right && bx > right)) return false;
        if (ax < left) ax = left;
        if (ax > right) ax = right;
        if (bx < left) bx = left;
        if (bx > right) bx = right;
    } else {
        return false;
    }
    if (ax == bx && ay == by) return false;
    *result = (gta_segment_t){{ax, ay}, {bx, by}};
    return true;
}
