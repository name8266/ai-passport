#include "view_motion.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>

int main(void)
{
    gta_motion_t motion;
    gta_motion_view_t v;
    gta_live_frame_t start = {
        .points={{0,0},{0,-12}}, .count=2, .course_deg=359,
        .next_m=265, .remaining_m=2000, .speed_kmh=36, .progress_pct=4,
        .sequence=255, .turn=GTA_STRAIGHT,
    };
    gta_live_frame_t end = start;
    end.sequence = 0;
    end.course_deg = 1;
    end.next_m -= 10;
    end.remaining_m -= 10;

    gta_motion_begin(&motion, &start, 1000, &end, 2000);
    assert(gta_motion_sample(&motion, 2000, &v));
    assert(v.rotation.sn < 0 && fabsf(v.south_m + 10) < 0.01f);
    assert(gta_motion_transform((gta_point_t){0,0}, v).y == -10);
    assert(gta_motion_rotate((gta_point_t){0,0}, v).y == 0);
    assert(gta_motion_rotate((gta_point_t){0,-100}, v).x > 0);
    assert(gta_motion_sample(&motion, 2300, &v));
    assert(fabsf(v.rotation.sn) < 0.001f && fabsf(v.south_m + 5) < 0.01f);
    assert(!gta_motion_sample(&motion, 2600, &v));
    assert(v.rotation.sn > 0 && v.east_m == 0 && v.south_m == 0);
    assert(gta_motion_transform((gta_point_t){0,0}, v).y == 0);
    assert(!gta_motion_sample(&motion, 6000, &v)); /* never extrapolate */

    gta_motion_begin(&motion, NULL, 0, &end, 2000);
    assert(!gta_motion_sample(&motion, 2000, &v) && v.rotation.sn > 0);
    gta_motion_begin(&motion, &start, 1000, &end, 3301);
    assert(!gta_motion_sample(&motion, 3301, &v));
    end.next_m -= 120; /* new cue geometry: never slide the incoming route */
    gta_motion_begin(&motion, &start, 1000, &end, 2000);
    assert(gta_motion_sample(&motion, 2000, &v) && v.south_m == 0);
    end.remaining_m += 500; /* reroute/discontinuity: immediate new view */
    gta_motion_begin(&motion, &start, 1000, &end, 2000);
    assert(!gta_motion_sample(&motion, 2000, &v));
    end.remaining_m = 1998;
    end.next_m = 263;
    end.course_deg = 190;
    gta_motion_begin(&motion, &start, 1000, &end, 2000);
    assert(!gta_motion_sample(&motion, 2000, &v)); /* heading jump */
    end.course_deg = 1;
    end.speed_kmh = UINT8_MAX;
    gta_motion_begin(&motion, &start, 1000, &end, 2000);
    assert(gta_motion_sample(&motion, 2000, &v) && v.south_m == 0);
    gta_motion_begin(&motion, &start, UINT32_MAX-80U, &end, 19U);
    assert(gta_motion_sample(&motion, 19U, &v));
    assert(!gta_motion_sample(&motion, 239U, &v)); /* 32-bit clock wraps */
    v = (gta_motion_view_t){.rotation={0.7071f, -0.7071f}, .east_m=40.0f};
    assert(gta_motion_transform((gta_point_t){INT16_MAX,INT16_MIN}, v).x == INT16_MAX);
    assert(gta_motion_rotate((gta_point_t){INT16_MIN,INT16_MAX}, v).x == INT16_MIN);
    puts("GTA map view motion bounds, heading wrap, and route discontinuities passed");
}
