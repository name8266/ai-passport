#include "live_protocol.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void map_only_fixture(void)
{
    _Static_assert(GTA_STRAIGHT == 0 && GTA_LEFT == 1 && GTA_RIGHT == 2 && GTA_ARRIVE == 3,
                   "Legacy turn IDs must remain stable");
    _Static_assert(GTA_MAP_ONLY == 4 && GTA_LIVE_PROTOCOL_VERSION >= 2,
                   "Map-only requires capability 2");
    gta_live_receiver_t rx = {0};
    gta_live_frame_t active = {0};
    uint8_t begin[] = {0x71, 42, 2, 4, 65, 0, 125, 0, 0, 0, 25, 12, 1};
    const uint8_t coords[] = {0x72, 42, 0, 2, 0, 0, 0, 0, 0, 0, 131, 255};
    const uint8_t road[] = {0x75, 42, 0, 1, 240, 255, 0, 0, 16, 0, 0, 0};
    const uint8_t end[] = {0x73, 42};
    assert(gta_live_decode(&rx,begin,sizeof begin,10,&active)==0);
    assert(gta_live_decode(&rx,coords,sizeof coords,20,&active)==0);
    assert(gta_live_decode(&rx,road,sizeof road,30,&active)==0);
    assert(gta_live_decode(&rx,end,sizeof end,40,&active)==1);
    assert(active.turn==GTA_MAP_ONLY && active.count==2 && active.road_count==1);
    assert(active.points[1].y==-125 && active.roads[0].a.x==-16);
    assert(active.next_m==65 && active.remaining_m==125 && active.speed_kmh==25);
    gta_point_t mark;
    assert(!gta_live_marker(&active,1,false,&mark)); /* No invented turn pin. */
    assert(gta_live_marker(&active,1,true,&mark)); /* Destination stays available. */
    begin[3]=5;
    assert(gta_live_decode(&rx,begin,sizeof begin,50,&active)==-1);
    assert(gta_live_decode(&rx,end,sizeof end,60,&active)==-1);
    assert(active.turn==GTA_MAP_ONLY && active.count==2 && active.road_count==1);
}

static void map_context_fixture(void)
{
    gta_live_receiver_t rx = {0};
    gta_live_frame_t f = {0};
    uint8_t begin[] = {0x71,55,2,4,63,0,110,0,0,0,34,20,0,2};
    uint8_t coords[] = {0x72,55,0,2,0,0,0,0,0,0,156,255};
    uint8_t triangle[] = {0x76,55,0,GTA_MAP_BUILDING,10,0,10,0,40,0,10,0,10,0,40,0};
    uint8_t icon[] = {0x76,55,1,GTA_MAP_SCHOOL,9,0,8,0};
    uint8_t end[] = {0x73,55};
    assert(!gta_live_decode(&rx,begin,sizeof begin,1,&f));
    assert(!gta_live_decode(&rx,coords,sizeof coords,2,&f));
    assert(!gta_live_decode(&rx,triangle,sizeof triangle,3,&f));
    assert(gta_live_decode(&rx,triangle,sizeof triangle,4,&f)==-1);
    assert(gta_live_decode(&rx,end,sizeof end,5,&f)==-1);
    assert(!gta_live_decode(&rx,begin,sizeof begin,7,&f));
    assert(!gta_live_decode(&rx,coords,sizeof coords,8,&f));
    assert(!gta_live_decode(&rx,triangle,sizeof triangle,9,&f));
    assert(gta_live_decode(&rx,icon,7,10,&f)==-1);
    assert(!gta_live_decode(&rx,icon,sizeof icon,11,&f));
    assert(gta_live_decode(&rx,end,sizeof end,12,&f)==1);
    assert(f.context_count==2 && f.context[1].kind==GTA_MAP_SCHOOL && f.context[0].p[1].x==40);
    assert(!gta_live_decode(&rx,begin,sizeof begin - 1,13,&f)); /* v2 still accepted. */
    assert(!gta_live_decode(&rx,coords,sizeof coords,14,&f));
    assert(gta_live_decode(&rx,end,sizeof end,15,&f)==1 && f.context_count==0);
}

static void map_real_name_fixture(void)
{
    gta_live_receiver_t rx={0};
    gta_live_frame_t f={0};
    const uint8_t begin[]={0x71,88,2,0,10,0,60,0,0,0,12,1,0,1};
    const uint8_t pos[]={0x72,88,0,2,0,0,0,0,0,0,236,255};
    uint8_t landmark[]={0x76,88,0,GTA_MAP_MEDICAL,90,0,40,0,21};
    uint8_t packet[20]={0x77,88,0,0};
    const uint8_t end[]={0x73,88};
    const char real[]="枣庄市人民医院";
    assert(strlen(real)==21 && (unsigned char)real[16]>=0x80U && (unsigned char)real[16]<0xC0U);
    assert(!gta_live_decode(&rx,begin,sizeof begin,1,&f));
    assert(!gta_live_decode(&rx,pos,sizeof pos,2,&f));
    assert(!gta_live_decode(&rx,landmark,sizeof landmark,3,&f));
    packet[3]=16; memcpy(packet+4,real+16,5);
    assert(gta_live_decode(&rx,packet,9,4,&f)==-1);
    packet[3]=0; memcpy(packet+4,real,16);
    assert(!gta_live_decode(&rx,packet,20,5,&f));
    packet[3]=16; memcpy(packet+4,real+16,5);
    assert(!gta_live_decode(&rx,packet,9,6,&f));
    assert(gta_live_decode(&rx,end,sizeof end,7,&f)==1);
    assert(strcmp(gta_live_name(&f,0),real)==0 && gta_live_name(&f,1)==NULL);
    for (unsigned bad=0;bad<4;++bad) {
        assert(!gta_live_decode(&rx,begin,sizeof begin,12,&f));
        assert(!gta_live_decode(&rx,pos,sizeof pos,13,&f));
        landmark[8]=3;
        assert(!gta_live_decode(&rx,landmark,sizeof landmark,14,&f));
        packet[3]=0;
        const uint8_t samples[][3]={{0xE0,0x80,0x80},{0xED,0xA0,0x80},{0xE2,0x80,0xAE}};
        if (bad<3) { memcpy(packet+4,samples[bad],3); assert(!gta_live_decode(&rx,packet,7,15,&f)); }
        assert(gta_live_decode(&rx,end,sizeof end,16,&f)==1);
        assert(gta_live_name(&f,0)==NULL && f.context_count==1 && f.count==2);
    }
}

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
    assert(gta_project_live((gta_segment_t){{-153, -174}, {-90, -162}}, GTA_DEFAULT_ZOOM + 1, &seg));
    assert(seg.a.x == 4 && seg.a.y < 28 && seg.b.x < 35);
    assert(gta_project_live((gta_segment_t){{94, 55}, {210, 160}}, GTA_DEFAULT_ZOOM + 1, &seg));
    assert(seg.b.x == GTA_MAP_W - 5 && seg.a.y > GTA_ANCHOR_Y);
    gta_live_frame_t pinned = {.count=3, .turn=GTA_RIGHT, .next_m=70, .remaining_m=125,
                               .points={{0,0},{0,-70},{55,-70}}};
    gta_point_t marker;
    assert(gta_live_marker(&pinned, GTA_DEFAULT_ZOOM, false, &marker));
    assert(marker.x == GTA_ANCHOR_X && marker.y == GTA_ANCHOR_Y - 56);
    assert(gta_live_marker(&pinned, GTA_DEFAULT_ZOOM, true, &marker));
    assert(marker.x == GTA_ANCHOR_X + 44);
    pinned.remaining_m = 350;
    assert(!gta_live_marker(&pinned, GTA_DEFAULT_ZOOM, true, &marker));
    pinned.next_m = 210;
    assert(!gta_live_marker(&pinned, GTA_DEFAULT_ZOOM, false, &marker));
    gta_point_t east = gta_live_rotate((gta_point_t){100,0},gta_live_heading(90));
    gta_point_t north = gta_live_rotate((gta_point_t){0,-100},gta_live_heading(90));
    assert(east.x == 0 && east.y == -100);
    assert(north.x == -100 && north.y == 0);
    pinned.next_m = 70;
    pinned.course_deg = 90;
    assert(gta_live_marker(&pinned, GTA_DEFAULT_ZOOM, false, &marker));
    assert(marker.x == GTA_ANCHOR_X - 56 && marker.y == GTA_ANCHOR_Y);
    assert(gta_project_live((gta_segment_t){{-300,-570},{300,-570}}, 0, &seg));
    assert(!gta_project_live((gta_segment_t){{-300,-570},{300,-570}}, GTA_DEFAULT_ZOOM, &seg));
    gta_point_t town = {0, -35}, wide, close;
    assert(gta_live_project_marker(town, 0, &wide));
    assert(gta_live_project_marker(town, GTA_ZOOM_LEVELS-1, &close));
    assert(close.x == wide.x && close.y < wide.y - 50);
    map_only_fixture();
    map_context_fixture();
    map_real_name_fixture();
    puts("GTA map-only v2, encrypted frame model, stale clear, road viewport, junction markers and heading: PASS");
}
