#pragma once

#include "nav_model.h"

enum {
    GTA_LIVE_PROTOCOL_VERSION = 4,
    GTA_LIVE_MAX_POINTS = 18,
    GTA_LIVE_MAX_ROADS = 12,
    GTA_PKT_MAX = 20,
    GTA_PKT_BEGIN = 0x71,
    GTA_PKT_POINTS = 0x72,
    GTA_PKT_END = 0x73,
    GTA_PKT_CLEAR = 0x74,
    GTA_PKT_ROADS = 0x75,
    GTA_PKT_FEATURE = 0x76,
    GTA_PKT_MAP_NAME = 0x77,
    GTA_LIVE_MAX_NAMES = 2,
    GTA_LIVE_NAME_BYTES = 24,
    GTA_LIVE_MAX_FEATURES = 7,
    GTA_LIVE_TTL_MS = 4500,
};

typedef enum {
    GTA_MAP_BUILDING = 0, GTA_MAP_RESIDENTIAL = 1, GTA_MAP_PARK = 2, GTA_MAP_WATER = 3,
    GTA_MAP_SCHOOL = 4, GTA_MAP_MEDICAL = 5, GTA_MAP_TRANSIT = 6, GTA_MAP_LANDMARK = 7,
    GTA_MAP_DISTRICT = 8
} gta_feature_kind_t;

typedef struct {
    gta_point_t p[3]; /* Area triangle vertices, or point in p[0]. */
    uint8_t kind;
} gta_map_feature_t;

typedef struct {
    uint8_t context_index;
    char text[GTA_LIVE_NAME_BYTES + 1];
} gta_map_name_t;

typedef struct {
    gta_point_t points[GTA_LIVE_MAX_POINTS]; /* signed meter offsets, east / south */
    gta_segment_t roads[GTA_LIVE_MAX_ROADS];
    gta_map_feature_t context[GTA_LIVE_MAX_FEATURES];
    gta_map_name_t names[GTA_LIVE_MAX_NAMES];
    uint16_t next_m;
    uint16_t remaining_m;
    uint16_t course_deg;
    uint8_t speed_kmh;
    uint8_t progress_pct;
    uint8_t sequence;
    uint8_t count;
    uint8_t road_count;
    uint8_t context_count, name_count;
    gta_turn_t turn;
} gta_live_frame_t;

typedef struct {
    gta_live_frame_t staging;
    uint32_t seen;
    uint32_t seen_roads;
    uint32_t seen_context;
    uint32_t begin_ms;
    uint8_t name_expected[GTA_LIVE_MAX_NAMES], name_received[GTA_LIVE_MAX_NAMES];
    bool receiving;
} gta_live_receiver_t;

/* Returns -1 for invalid, 0 for accepted partial, 1 for committed, 2 for clear. */
int gta_live_decode(gta_live_receiver_t *rx, const uint8_t *packet, size_t len,
                    uint32_t now_ms, gta_live_frame_t *output);
const char *gta_live_name(const gta_live_frame_t *frame, unsigned feature_index);
bool gta_live_fresh(uint32_t received_ms, uint32_t now_ms);
bool gta_project_live(gta_segment_t world, unsigned zoom, gta_segment_t *result);

bool gta_live_marker_world(const gta_live_frame_t *frame, bool destination, gta_point_t *out);
bool gta_live_project_marker(gta_point_t rotated, unsigned zoom, gta_point_t *out);
bool gta_live_marker(const gta_live_frame_t *frame, unsigned zoom, bool destination, gta_point_t *out);

typedef struct { float cs, sn; } gta_live_view_t;
gta_live_view_t gta_live_heading(unsigned course);
gta_point_t gta_live_rotate(gta_point_t point, gta_live_view_t view);
