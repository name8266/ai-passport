#include "view_motion.h"

#include <limits.h>
#include <math.h>

static gta_live_view_t rotation(float course)
{
    const float rad = course * 0.0174532925199433f;
    return (gta_live_view_t){cosf(rad), sinf(rad)};
}

static bool points_ahead(const gta_live_frame_t *frame, gta_live_view_t heading)
{
    if (frame->count < 2 || frame->count > GTA_LIVE_MAX_POINTS) return false;
    const gta_point_t start = frame->points[0];
    for (unsigned i = 1; i < frame->count; ++i) {
        const float x = frame->points[i].x - start.x;
        const float y = frame->points[i].y - start.y;
        const float length = hypotf(x, y);
        if (length < 5.0f) continue;
        return x*heading.sn - y*heading.cs >= length*0.82f;
    }
    return false;
}

void gta_motion_begin(gta_motion_t *motion, const gta_live_frame_t *old_frame,
                      uint32_t old_ms, const gta_live_frame_t *new_frame,
                      uint32_t new_ms)
{
    *motion = (gta_motion_t){0};
    if (!new_frame) return;
    motion->start_ms = new_ms;
    motion->course_deg = new_frame->course_deg % 360U;
    const uint32_t gap_ms = new_ms - old_ms; /* monotonic clock, wraps safely */
    if (!old_frame || old_frame->course_deg >= 360U || new_frame->course_deg >= 360U ||
        old_frame->sequence == new_frame->sequence ||
        gap_ms < 80U || gap_ms > 2200U ||
        old_frame->progress_pct > new_frame->progress_pct ||
        new_frame->progress_pct - old_frame->progress_pct > 3 ||
        new_frame->remaining_m > old_frame->remaining_m + 4 ||
        new_frame->turn == GTA_ARRIVE) return;

    const int delta = ((int)motion->course_deg - old_frame->course_deg + 540) % 360 - 180;
    if (delta < -75 || delta > 75) return;
    motion->yaw_delta_deg = (int16_t)delta;

    const int advance = (int)old_frame->remaining_m - new_frame->remaining_m;
    const int next_advance = (int)old_frame->next_m - new_frame->next_m;
    const bool same_cue = old_frame->turn == new_frame->turn &&
                          new_frame->turn != GTA_MAP_ONLY &&
                          new_frame->next_m > 12U &&
                          next_advance >= advance - 5 && next_advance <= advance + 5;
    const gta_live_view_t middle = rotation((float)old_frame->course_deg + (float)delta*0.5f);
    if (old_frame->remaining_m != UINT16_MAX && advance >= 2 && advance <= 40 &&
        delta >= -28 && delta <= 28 && same_cue &&
        old_frame->speed_kmh != UINT8_MAX && new_frame->speed_kmh != UINT8_MAX &&
        old_frame->speed_kmh >= 4 && new_frame->speed_kmh >= 4 &&
        points_ahead(old_frame, middle) && points_ahead(new_frame, middle)) {
        const unsigned sum_speed = (unsigned)old_frame->speed_kmh + new_frame->speed_kmh;
        const float plausible = sum_speed * gap_ms / 7200.0f;
        if ((float)advance <= plausible*1.7f + 5.0f &&
            (float)advance >= plausible*0.35f - 4.0f) {
            /* New points are centered at the new fix. At the start, render them
             * relative to a camera behind that fix. Never overshoot the fix. */
            motion->east_m = advance * middle.sn;
            motion->south_m = -advance * middle.cs;
        }
    }
    if (!motion->yaw_delta_deg && motion->east_m == 0.0f && motion->south_m == 0.0f)
        return;
    const unsigned span = gap_ms*3U/4U;
    motion->duration_ms = (uint16_t)(span < 220U ? 220U : span > 600U ? 600U : span);
}

bool gta_motion_sample(const gta_motion_t *motion, uint32_t now_ms,
                       gta_motion_view_t *view)
{
    const uint32_t elapsed = now_ms - motion->start_ms;
    float tail = 0.0f;
    bool active = motion->duration_ms && elapsed < motion->duration_ms;
    if (active) {
        const float t = (float)elapsed / motion->duration_ms;
        tail = 1.0f - t*t*(3.0f - 2.0f*t);
    }
    *view = (gta_motion_view_t){
        .rotation = rotation(motion->course_deg - motion->yaw_delta_deg*tail),
        .east_m = motion->east_m*tail,
        .south_m = motion->south_m*tail,
    };
    return active;
}

static int16_t round_axis(float value)
{
    if (value < INT16_MIN) return INT16_MIN;
    if (value > INT16_MAX) return INT16_MAX;
    return (int16_t)lroundf(value);
}

static gta_point_t rotate(float x, float y, gta_live_view_t view)
{
    return (gta_point_t){round_axis(x*view.cs + y*view.sn),
                         round_axis(-x*view.sn + y*view.cs)};
}

gta_point_t gta_motion_rotate(gta_point_t point, gta_motion_view_t view)
{
    return rotate(point.x, point.y, view.rotation);
}

gta_point_t gta_motion_transform(gta_point_t point, gta_motion_view_t view)
{
    return rotate(point.x + view.east_m, point.y + view.south_m, view.rotation);
}
