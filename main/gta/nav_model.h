#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { int16_t x, y; } gta_point_t;
typedef struct { gta_point_t a, b; } gta_segment_t;
/* 0–3 are stable wire IDs; map-only preserves geometry, never invents a turn. */
typedef enum {
    GTA_STRAIGHT = 0, GTA_LEFT = 1, GTA_RIGHT = 2, GTA_ARRIVE = 3, GTA_MAP_ONLY = 4
} gta_turn_t;
typedef enum { GTA_RUNNING, GTA_PAUSED, GTA_DONE } gta_mode_t;
typedef enum { GTA_ZOOM_IN, GTA_ZOOM_OUT, GTA_TOGGLE, GTA_RESTART } gta_input_t;

typedef struct {
    gta_mode_t mode;
    uint32_t progress_cm;
    uint8_t zoom;
} gta_nav_t;

typedef struct {
    gta_point_t player;
    uint16_t next_m;
    uint16_t remaining_m;
    uint8_t leg;
    gta_turn_t turn;
} gta_snapshot_t;

enum { GTA_MAP_W = 240, GTA_MAP_H = 320, GTA_ANCHOR_X = 120, GTA_ANCHOR_Y = 201,
       GTA_SIM_KMH = 36, GTA_ZOOM_LEVELS = 7, GTA_DEFAULT_ZOOM = 3, GTA_STREET_COUNT = 15, GTA_ROUTE_COUNT = 7 };

static inline int gta_zoom_scale(unsigned zoom)
{
    static const uint8_t scales[GTA_ZOOM_LEVELS] = {30, 45, 60, 80, 110, 150, 195};
    return scales[zoom < GTA_ZOOM_LEVELS ? zoom : GTA_ZOOM_LEVELS - 1];
}

extern const gta_segment_t gta_streets[GTA_STREET_COUNT];
extern const gta_point_t gta_route[GTA_ROUTE_COUNT];

void gta_init(gta_nav_t *nav);
void gta_advance(gta_nav_t *nav, uint32_t elapsed_ms);
void gta_input(gta_nav_t *nav, gta_input_t input);
gta_snapshot_t gta_snapshot(const gta_nav_t *nav);
bool gta_project(gta_segment_t world, gta_point_t camera, unsigned zoom, gta_segment_t *result);
