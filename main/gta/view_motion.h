#pragma once

#include "live_protocol.h"

/* Presentation only. Route cues, validity, and the link watchdog do not change. */
typedef struct {
    uint32_t start_ms;
    uint16_t duration_ms;
    uint16_t course_deg;
    int16_t yaw_delta_deg;
    float east_m;
    float south_m;
} gta_motion_t;

typedef struct {
    gta_live_view_t rotation;
    float east_m;
    float south_m;
} gta_motion_view_t;

/* A null old frame means a new session, route, or return from stale data. */
void gta_motion_begin(gta_motion_t *motion, const gta_live_frame_t *old_frame,
                      uint32_t old_ms, const gta_live_frame_t *new_frame,
                      uint32_t new_ms);

/* Fill the view even when false (the newest pose, no remaining motion). */
bool gta_motion_sample(const gta_motion_t *motion, uint32_t now_ms,
                       gta_motion_view_t *view);

/* Orientation only, for the compass; ignores camera shift. */
gta_point_t gta_motion_rotate(gta_point_t point, gta_motion_view_t view);

/* Transform the newest frame's east/south offset before viewport projection. */
gta_point_t gta_motion_transform(gta_point_t point, gta_motion_view_t view);
