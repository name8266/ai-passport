#include "nav_model.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>

static void test_replay(void)
{
    gta_nav_t nav;
    gta_init(&nav);
    gta_snapshot_t shot = gta_snapshot(&nav);
    assert(nav.mode == GTA_RUNNING && nav.zoom == GTA_DEFAULT_ZOOM);
    assert(shot.player.x == 0 && shot.player.y == 210);
    assert(shot.next_m == 150 && shot.remaining_m == 605 && shot.turn == GTA_RIGHT);
    gta_advance(&nav, 3000);
    shot = gta_snapshot(&nav);
    assert(shot.leg == 0 && shot.player.y == 180 && shot.next_m == 120);
    gta_input(&nav, GTA_TOGGLE);
    gta_advance(&nav, 140000);
    assert(nav.mode == GTA_PAUSED && nav.progress_cm == 3000);
    gta_input(&nav, GTA_TOGGLE);
    gta_advance(&nav, 12000);
    shot = gta_snapshot(&nav);
    assert(shot.leg == 1 && shot.player.y == 60 && shot.next_m == 100 && shot.turn == GTA_LEFT);
    gta_advance(&nav, 10000);
    assert(gta_snapshot(&nav).leg == 2);
    gta_advance(&nav, UINT32_MAX);
    shot = gta_snapshot(&nav);
    assert(nav.mode == GTA_DONE && shot.turn == GTA_ARRIVE && shot.remaining_m == 0);
    assert(shot.player.x == 55 && shot.player.y == -100);
    gta_advance(&nav, 400);
    assert(nav.progress_cm == 60500);
    gta_input(&nav, GTA_TOGGLE);
    assert(nav.mode == GTA_RUNNING && nav.progress_cm == 0);
    gta_advance(&nav, 9000);
    gta_input(&nav, GTA_RESTART);
    assert(nav.mode == GTA_RUNNING && nav.progress_cm == 0);
}

static void test_view(void)
{
    gta_nav_t nav;
    gta_init(&nav);
    for (int i = 0; i < 12; ++i) gta_input(&nav, GTA_ZOOM_IN);
    assert(nav.zoom == GTA_ZOOM_LEVELS - 1);
    for (int i = 0; i < 12; ++i) gta_input(&nav, GTA_ZOOM_OUT);
    assert(nav.zoom == 0);
    const gta_point_t camera = {0, 0};
    gta_segment_t got;
    assert(gta_project((gta_segment_t){{-200, 0}, {200, 0}}, camera, GTA_DEFAULT_ZOOM, &got));
    assert(got.a.x == 3 && got.b.x == GTA_MAP_W - 4 && got.b.y == GTA_ANCHOR_Y);
    assert(gta_project((gta_segment_t){{0, 200}, {0, -200}}, camera, GTA_DEFAULT_ZOOM + 1, &got));
    assert(got.a.y == GTA_MAP_H - 4 && got.b.y == 3);
    assert(!gta_project((gta_segment_t){{450, -200}, {450, 200}}, camera, 0, &got));
    assert(!gta_project((gta_segment_t){{1, 1}, {2, 2}}, camera, 0, &got));
    assert(gta_project((gta_segment_t){{-320,-500},{320,-500}}, camera, 0, &got));
    assert(!gta_project((gta_segment_t){{-320,-500},{320,-500}}, camera, GTA_DEFAULT_ZOOM, &got));
    assert(gta_zoom_scale(0) == 30 && gta_zoom_scale(GTA_ZOOM_LEVELS-1) == 195);
    for (unsigned i = 1; i < GTA_ZOOM_LEVELS; ++i) assert(gta_zoom_scale(i) > gta_zoom_scale(i-1));
}

int main(void)
{
    test_replay();
    test_view();
    puts("GTA mock replay and projection: PASS");
    return 0;
}
