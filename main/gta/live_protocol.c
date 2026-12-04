#include "live_protocol.h"
#include <math.h>

static unsigned u16le(const uint8_t *p) { return (unsigned)p[0] | ((unsigned)p[1] << 8); }
static int16_t i16le(const uint8_t *p)
{
    unsigned n = u16le(p);
    return (int16_t)(n > 32767U ? (int)n - 65536 : (int)n);
}

bool gta_live_fresh(uint32_t received_ms, uint32_t now_ms)
{
    return now_ms - received_ms < GTA_LIVE_TTL_MS;
}

int gta_live_decode(gta_live_receiver_t *rx, const uint8_t *p, size_t n,
                    uint32_t ms, gta_live_frame_t *output)
{
    if (n < 2 || n > GTA_PKT_MAX) return -1;
    if (p[0] == GTA_PKT_CLEAR && n == 2) {
        rx->receiving = false;
        return 2;
    }
    if (p[0] == GTA_PKT_BEGIN) {
        rx->receiving = false;
        if ((n != 10 && n != 12 && n != 13) || p[2] < 2 || p[2] > GTA_LIVE_MAX_POINTS || p[3] > GTA_ARRIVE ||
            u16le(&p[8]) > 359 || (n >= 12 && p[11] > 100) || (n == 13 && p[12] > GTA_LIVE_MAX_ROADS)) return -1;
        rx->staging = (gta_live_frame_t){
            .sequence = p[1], .count = p[2], .turn = (gta_turn_t)p[3],
            .next_m = u16le(&p[4]), .remaining_m = u16le(&p[6]),
            .course_deg = u16le(&p[8]),
            .speed_kmh = n >= 12 ? p[10] : 255, .progress_pct = n >= 12 ? p[11] : 0, .road_count = n == 13 ? p[12] : 0,
        };
        rx->seen = 0;
        rx->seen_roads = 0;
        rx->begin_ms = ms;
        rx->receiving = true;
        return 0;
    }
    if (!rx->receiving || p[1] != rx->staging.sequence || ms - rx->begin_ms > 1800U) return -1;
    if (p[0] == GTA_PKT_POINTS) {
        if (n < 8 || (n - 4) % 4) return -1;
        unsigned start = p[2], count = p[3];
        if (count != (n - 4) / 4 || start + count > rx->staging.count) return -1;
        for (unsigned i = 0; i < count; ++i) {
            gta_point_t v = {i16le(&p[4 + i * 4]), i16le(&p[6 + i * 4])};
            if (v.x < -1200 || v.x > 1200 || v.y < -1200 || v.y > 1200) {
                rx->receiving = false;
                return -1;
            }
            rx->staging.points[start + i] = v;
            rx->seen |= UINT32_C(1) << (start + i);
        }
        return 0;
    }
    if (p[0] == GTA_PKT_ROADS) {
        if (n < 12 || (n - 4) % 8) return -1;
        unsigned start = p[2], count = p[3];
        if (count != (n - 4) / 8 || start + count > rx->staging.road_count) return -1;
        for (unsigned i = 0; i < count; ++i) {
            const uint8_t *q = &p[4 + i * 8];
            gta_segment_t v = {{i16le(q), i16le(q + 2)}, {i16le(q + 4), i16le(q + 6)}};
            if (v.a.x < -1200 || v.a.x > 1200 || v.a.y < -1200 || v.a.y > 1200 ||
                v.b.x < -1200 || v.b.x > 1200 || v.b.y < -1200 || v.b.y > 1200) {
                rx->receiving = false;
                return -1;
            }
            rx->staging.roads[start + i] = v;
            rx->seen_roads |= UINT32_C(1) << (start + i);
        }
        return 0;
    }
    if (p[0] == GTA_PKT_END && n == 2) {
        rx->receiving = false;
        if (rx->seen != (UINT32_C(1) << rx->staging.count) - 1U ||
            rx->seen_roads != (UINT32_C(1) << rx->staging.road_count) - 1U) return -1;
        *output = rx->staging;
        return 1;
    }
    return -1;
}

/* Integer Cohen-Sutherland clipping for diagonal GPS segments. Coordinates
 * are bounded on receive. Trivial rejects avoid dividing by a zero delta. */
static unsigned outside(int x, int y)
{
    return (x < 4 ? 1U : x > GTA_MAP_W - 5 ? 2U : 0U) |
           (y < 4 ? 4U : y > GTA_MAP_H - 5 ? 8U : 0U);
}

bool gta_project_live(gta_segment_t world, unsigned zoom, gta_segment_t *out)
{
    const int scales[] = {45, 72, 110};
    int s = scales[zoom < 3 ? zoom : 2];
    int x0 = GTA_ANCHOR_X + world.a.x * s / 100, y0 = GTA_ANCHOR_Y + world.a.y * s / 100;
    int x1 = GTA_ANCHOR_X + world.b.x * s / 100, y1 = GTA_ANCHOR_Y + world.b.y * s / 100;
    for (int tries = 0; tries < 8; ++tries) {
        unsigned a = outside(x0, y0), b = outside(x1, y1);
        if (!(a | b)) {
            *out = (gta_segment_t){{x0, y0}, {x1, y1}};
            return x0 != x1 || y0 != y1;
        }
        if (a & b) return false;
        unsigned c = a ? a : b;
        int x, y;
        if (c & 12U) {
            y = c & 4U ? 4 : GTA_MAP_H - 5;
            x = x0 + (x1 - x0) * (y - y0) / (y1 - y0);
        } else {
            x = c & 1U ? 4 : GTA_MAP_W - 5;
            y = y0 + (y1 - y0) * (x - x0) / (x1 - x0);
        }
        if (a) { x0 = x; y0 = y; }
        else { x1 = x; y1 = y; }
    }
    return false;
}

bool gta_circle_clip(gta_segment_t *seg, int center, int radius)
{
    const int sx = seg->a.x - center, sy = seg->a.y - center;
    const int dx = seg->b.x - seg->a.x, dy = seg->b.y - seg->a.y;
    const int length = dx * dx + dy * dy;
    if (!length) return false;
    const int dot = sx * dx + sy * dy;
    const int outside_radius = sx * sx + sy * sy - radius * radius;
    const float disc = (float)dot * dot - (float)length * outside_radius;
    if (disc <= 0.0f) return false;
    const float root = sqrtf(disc);
    const float first = (-dot - root) / length;
    const float last = (-dot + root) / length;
    const float from = first > 0 ? first : 0, to = last < 1 ? last : 1;
    if (from >= to) return false;
    const int ax = seg->a.x, ay = seg->a.y;
    seg->a = (gta_point_t){(int16_t)lroundf(ax + dx * from), (int16_t)lroundf(ay + dy * from)};
    seg->b = (gta_point_t){(int16_t)lroundf(ax + dx * to), (int16_t)lroundf(ay + dy * to)};
    return true;
}
