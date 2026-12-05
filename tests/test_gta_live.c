#include "live_protocol.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    gta_live_receiver_t rx = {0};
    gta_live_frame_t frame = {0};
    /* Same byte fixture as the phone wire encoder: two signed coordinates. */
    uint8_t start[] = {0x71, 19, 2, 2, 120, 0, 53, 2, 14, 1};
    const uint8_t part[] = {0x72, 19, 0, 2, 246, 255, 0, 0, 40, 0, 200, 255};
    const uint8_t end[] = {0x73, 19};
    const uint8_t clear[] = {0x74, 20};
    assert(gta_live_decode(&rx, end, sizeof end, 0, &frame) == -1);
    assert(gta_live_decode(&rx, start, sizeof start, 10, &frame) == 0);
    assert(gta_live_decode(&rx, end, sizeof end, 20, &frame) == -1);
    assert(gta_live_decode(&rx, start, sizeof start, 100, &frame) == 0);
    assert(gta_live_decode(&rx, part, sizeof part, 120, &frame) == 0);
    assert(gta_live_decode(&rx, end, sizeof end, 140, &frame) == 1);
    assert(frame.next_m == 120 && frame.remaining_m == 565 && frame.course_deg == 270);
    assert(frame.points[0].x == -10 && frame.points[1].y == -56 && frame.turn == GTA_RIGHT);
    assert(gta_live_decode(&rx, start, sizeof start, 180, &frame) == 0);
    assert(gta_live_decode(&rx, part, sizeof part, 2400, &frame) == -1);
    assert(gta_live_decode(&rx, clear, sizeof clear, 2410, &frame) == 2);
    assert(gta_live_fresh(UINT32_MAX - 10, 50));
    assert(!gta_live_fresh(100, 4600));
    start[2] = 19;
    assert(gta_live_decode(&rx, start, sizeof start, 5000, &frame) == -1);
    const uint8_t extended[] = {0x71, 19, 2, 2, 120, 0, 53, 2, 14, 1, 36, 25, 1};
    const uint8_t street[] = {0x75, 19, 0, 1, 248, 255, 0, 0, 20, 0, 250, 255};
    assert(gta_live_decode(&rx, extended, sizeof extended, 5100, &frame) == 0);
    assert(gta_live_decode(&rx, part, sizeof part, 5120, &frame) == 0);
    assert(gta_live_decode(&rx, end, sizeof end, 5140, &frame) == -1);
    assert(gta_live_decode(&rx, extended, sizeof extended, 5200, &frame) == 0);
    assert(gta_live_decode(&rx, street, sizeof street, 5210, &frame) == 0);
    assert(gta_live_decode(&rx, part, sizeof part, 5220, &frame) == 0);
    assert(gta_live_decode(&rx, end, sizeof end, 5240, &frame) == 1);
    assert(frame.road_count == 1 && frame.roads[0].a.x == -8 && frame.roads[0].b.y == -6);
    assert(frame.speed_kmh == 36 && frame.progress_pct == 25);
    gta_segment_t seg;
    assert(gta_project_live((gta_segment_t){{-1200, 1200}, {1200, -1200}}, 1, &seg));
    assert(seg.a.y <= GTA_MAP_H - 5 && seg.b.y >= 4);
    assert(!gta_project_live((gta_segment_t){{0, -800}, {10, -850}}, 1, &seg));
    /* Formerly hidden by circular clipping; visible on the rectangular panel. */
    assert(gta_project_live((gta_segment_t){{-153, -174}, {-90, -162}}, 2, &seg));
    assert(seg.a.x == 4 && seg.a.y < 28 && seg.b.x < 35);
    assert(gta_project_live((gta_segment_t){{94, 55}, {210, 160}}, 2, &seg));
    assert(seg.b.x == GTA_MAP_W - 5 && seg.a.y > GTA_ANCHOR_Y);
    gta_live_frame_t pinned = {.count=3, .turn=GTA_RIGHT, .next_m=70, .remaining_m=125,
                               .points={{0,0},{0,-70},{55,-70}}};
    gta_point_t marker;
    assert(gta_live_marker(&pinned, 1, false, &marker));
    assert(marker.x == GTA_ANCHOR_X && marker.y == GTA_ANCHOR_Y - 50);
    assert(gta_live_marker(&pinned, 1, true, &marker));
    assert(marker.x == GTA_ANCHOR_X + 39);
    pinned.remaining_m = 350;
    assert(!gta_live_marker(&pinned, 1, true, &marker));
    pinned.next_m = 210;
    assert(!gta_live_marker(&pinned, 1, false, &marker));
    gta_point_t east = gta_live_rotate((gta_point_t){100,0},gta_live_heading(90));
    gta_point_t north = gta_live_rotate((gta_point_t){0,-100},gta_live_heading(90));
    assert(east.x == 0 && east.y == -100);
    assert(north.x == -100 && north.y == 0);
    pinned.next_m = 70;
    pinned.course_deg = 90;
    assert(gta_live_marker(&pinned, 1, false, &marker));
    assert(marker.x == GTA_ANCHOR_X - 50 && marker.y == GTA_ANCHOR_Y);
    puts("GTA encrypted frame model, stale clear, road viewport, junction markers and heading: PASS");
}
