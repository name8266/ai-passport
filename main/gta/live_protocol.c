#include "live_protocol.h"
#include <math.h>
#include <string.h>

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

/* Reject malformed, overlong, surrogate, embedded NUL and control text
 * before the UTF-8 buffer reaches LVGL. Labels are optional map context. */
static bool valid_map_name(const uint8_t *s, size_t n)
{
    bool visible = false;
    for (size_t i=0; i<n;) {
        const uint8_t b=s[i++];
        uint32_t cp, minimum;
        unsigned extra;
        if (b < 0x80U) { cp=b; minimum=0; extra=0; }
        else if (b >= 0xC2U && b <= 0xDFU) { cp=b&31U; minimum=0x80U; extra=1; }
        else if (b >= 0xE0U && b <= 0xEFU) { cp=b&15U; minimum=0x800U; extra=2; }
        else if (b >= 0xF0U && b <= 0xF4U) { cp=b&7U; minimum=0x10000U; extra=3; }
        else return false;
        if (i+extra > n) return false;
        while (extra--) {
            const uint8_t q=s[i++];
            if ((q&0xC0U)!=0x80U) return false;
            cp=(cp<<6)|(q&63U);
        }
        if (cp<minimum || cp>0x10FFFFU || cp<32U || (cp>=0x7FU && cp<=0x9FU) ||
            (cp>=0xD800U && cp<=0xDFFFU) || (cp>=0x200BU && cp<=0x200FU) ||
            (cp>=0x2028U && cp<=0x202EU) || (cp>=0x2060U && cp<=0x206FU) ||
            cp==0xFEFFU) return false;
        if (cp != ' ' && cp != 0x3000U) visible=true;
    }
    return visible;
}

const char *gta_live_name(const gta_live_frame_t *frame, unsigned feature_index)
{
    for (unsigned i=0; i<frame->name_count && i<GTA_LIVE_MAX_NAMES; ++i)
        if (frame->names[i].context_index==feature_index && frame->names[i].text[0])
            return frame->names[i].text;
    return NULL;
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
        if ((n != 10 && n != 12 && n != 13 && n != 14) || p[2] < 2 || p[2] > GTA_LIVE_MAX_POINTS || p[3] > GTA_MAP_ONLY ||
            u16le(&p[8]) > 359 || (n >= 12 && p[11] > 100) || (n >= 13 && p[12] > GTA_LIVE_MAX_ROADS) ||
            (n == 14 && p[13] > GTA_LIVE_MAX_FEATURES)) return -1;
        rx->staging = (gta_live_frame_t){
            .sequence = p[1], .count = p[2], .turn = (gta_turn_t)p[3],
            .next_m = u16le(&p[4]), .remaining_m = u16le(&p[6]),
            .course_deg = u16le(&p[8]),
            .speed_kmh = n >= 12 ? p[10] : 255, .progress_pct = n >= 12 ? p[11] : 0, .road_count = n >= 13 ? p[12] : 0,
            .context_count = n == 14 ? p[13] : 0,
        };
        rx->seen = 0;
        rx->seen_roads = 0;
        rx->seen_context = 0;
        memset(rx->name_expected,0,sizeof rx->name_expected);
        memset(rx->name_received,0,sizeof rx->name_received);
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
    if (p[0] == GTA_PKT_FEATURE) {
        if (n < 8 || p[2] >= rx->staging.context_count || p[3] > GTA_MAP_DISTRICT ||
            (rx->seen_context & (UINT32_C(1) << p[2]))) return -1;
        gta_map_feature_t feature = {.kind = p[3]};
        const unsigned count = feature.kind <= GTA_MAP_WATER ? 3U : 1U;
        const bool named = count == 1 && n == 9U;
        if (n != 4U + count*4U && !named) return -1;
        if (named && (!p[8] || p[8]>GTA_LIVE_NAME_BYTES ||
                      rx->staging.name_count>=GTA_LIVE_MAX_NAMES)) return -1;
        for (unsigned i = 0; i < count; ++i) {
            const gta_point_t v = {i16le(&p[4 + i*4]), i16le(&p[6 + i*4])};
            if (v.x < -1200 || v.x > 1200 || v.y < -1200 || v.y > 1200) return -1;
            feature.p[i] = v;
        }
        if (count == 3U) {
            const gta_point_t a=feature.p[0], b=feature.p[1], c=feature.p[2];
            if ((b.x-a.x)*(c.y-a.y) == (b.y-a.y)*(c.x-a.x)) return -1;
        }
        if (named) {
            const unsigned slot=rx->staging.name_count++;
            rx->staging.names[slot].context_index=p[2];
            rx->name_expected[slot]=p[8];
        }
        rx->staging.context[p[2]] = feature;
        rx->seen_context |= UINT32_C(1) << p[2];
        return 0;
    }
    if (p[0] == GTA_PKT_MAP_NAME) {
        if (n<5 || p[2]>=rx->staging.context_count) return -1;
        for (unsigned i=0; i<rx->staging.name_count; ++i) {
            if (rx->staging.names[i].context_index!=p[2]) continue;
            const unsigned start=p[3], count=(unsigned)n-4U;
            if (start!=rx->name_received[i] || start+count>rx->name_expected[i]) return -1;
            memcpy(rx->staging.names[i].text+start,p+4,count);
            rx->name_received[i]+=(uint8_t)count;
            return 0;
        }
        return -1;
    }
    if (p[0] == GTA_PKT_END && n == 2) {
        rx->receiving = false;
        if (rx->seen != (UINT32_C(1) << rx->staging.count) - 1U ||
            rx->seen_roads != (UINT32_C(1) << rx->staging.road_count) - 1U ||
            rx->seen_context != (UINT32_C(1) << rx->staging.context_count) - 1U) return -1;
        for (unsigned i=0; i<rx->staging.name_count; ++i) {
            char *label=rx->staging.names[i].text;
            const unsigned wanted=rx->name_expected[i];
            if (rx->name_received[i]!=wanted ||
                !valid_map_name((const uint8_t *)label,wanted)) label[0]='\0';
            else label[wanted]='\0';
        }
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
    const int s = gta_zoom_scale(zoom);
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


gta_live_view_t gta_live_heading(unsigned course)
{
    const float rad = (course % 360U) * 0.0174532925199433f;
    return (gta_live_view_t){cosf(rad), sinf(rad)};
}
gta_point_t gta_live_rotate(gta_point_t p, gta_live_view_t view)
{
    return (gta_point_t){(int16_t)lroundf(p.x * view.cs + p.y * view.sn),
                         (int16_t)lroundf(-p.x * view.sn + p.y * view.cs)};
}

bool gta_live_marker_world(const gta_live_frame_t *frame, bool destination, gta_point_t *out)
{
    if (!frame || !out || frame->count < 2 || frame->count > GTA_LIVE_MAX_POINTS) return false;
    if (!destination && (frame->turn != GTA_LEFT && frame->turn != GTA_RIGHT)) return false;
    if (!destination && (frame->next_m < 6 || frame->next_m > 230)) return false;
    const float target = destination ? frame->remaining_m : frame->next_m;
    if (destination && (target < 12 || target > 320)) return false;
    float left = target;
    gta_point_t location = frame->points[frame->count - 1];
    bool reached = false;
    for (unsigned i = 1; i < frame->count; ++i) {
        gta_point_t a = frame->points[i - 1], b = frame->points[i];
        float dx = b.x - a.x, dy = b.y - a.y, len = sqrtf(dx * dx + dy * dy);
        if (len < 0.1f) continue;
        if (left <= len) {
            if (!destination) location = (gta_point_t){(int16_t)lroundf(a.x + dx * left / len), (int16_t)lroundf(a.y + dy * left / len)};
            reached = true;
            if (!destination) break;
        }
        left -= len;
    }
    /* Do not mistake the end of a truncated slice for the destination. */
    if (destination && fabsf(left) > 12.0f) return false;
    if (!destination && !reached) return false;
    *out = location;
    return true;
}

bool gta_live_project_marker(gta_point_t location, unsigned zoom, gta_point_t *out)
{
    const int s = gta_zoom_scale(zoom);
    int x = GTA_ANCHOR_X + location.x * s / 100, y = GTA_ANCHOR_Y + location.y * s / 100;
    if (x < 12 || x > GTA_MAP_W - 13 || y < 63 || y > GTA_MAP_H - 44) return false;
    *out = (gta_point_t){(int16_t)x, (int16_t)y};
    return true;
}

bool gta_live_marker(const gta_live_frame_t *frame, unsigned zoom, bool destination, gta_point_t *out)
{
    gta_point_t world;
    if (!out || !gta_live_marker_world(frame, destination, &world)) return false;
    return gta_live_project_marker(gta_live_rotate(world, gta_live_heading(frame->course_deg)), zoom, out);
}
