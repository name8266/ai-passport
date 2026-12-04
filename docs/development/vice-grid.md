<p align="right"><a href="vice-grid.zh_CN.md">简体中文</a> · <strong>English</strong></p>

# Vice Grid: AI Passport navigation prototype

The `feature/gta-nav` firmware boots directly into an original, portrait-format
minimap inspired by game HUDs. It replays a fictional 605 m street route at a
simulated 36 km/h and shows the next maneuver, remaining turn distance and
total route distance. The simulation is always labeled **SIM** and is never
treated as real navigation. Long-press Up to switch to the separate **PHONE**
screen; the board starts a Bluetooth LE peripheral but does not use Wi-Fi or GNSS.

| Button | Action |
| --- | --- |
| Up / down | Zoom in / out, three levels |
| OK | Pause or resume; at the finish, replay |
| Hold OK | Restart the simulation without changing zoom |
| Hold Up | Switch between the offline simulation and phone guidance |

The screen uses the official Passport BSP and LVGL. The app owns the display
objects for its lifetime, with a single LVGL timer; button callbacks only post
queue events. Streets and paths are vectors and use no full-frame bitmap or
imported game art. ESP-IDF 5.5.3 and the existing partition layout are unchanged.
Disable `CONFIG_PASSPORT_GTA_NAV` using the “Passport application” menu to build
the original reference demo instead. In the independent gate this option
defaults to on for the current branch.

Use the repository validation gate before device testing. On the device, check
the boot screen, all three buttons, replay after a finish, readability on the
rounded panel, and sustained refresh without errors.

### iPhone companion (prototype)

The SwiftUI companion is under `companion/ios/`. Run `xcodegen generate` there,
open `ViceGrid.xcodeproj`, select your development team and physical iPhone,
and build in Xcode. Import a single-track GPX from Files, connect to **ViceGrid**
and start GPS guidance. An optional local road GeoJSON can give the screen real
street context; import a small authorized LineString/MultiLineString extract
near your route, in WGS84. Add and respect any data-source attribution. The app
does not fetch a road dataset, plan/reroute a motorcycle trip, or determine legal
road access. Navigation points are processed locally; the OS-provided map
preview may load basemap tiles from Apple.

The display uses a full-bleed 240×320 portrait street map, dark street lines, magenta course,
a rider chevron and an amber progress bar. Without a road file, real phone mode
draws the imported route alone, never fictitious roads. The BLE protocol uses
bounded compact writes and assembles complete frames before display; a
disconnect, explicit clear, or 4.5-second stale timeout removes the direction.
The client uses background-location and central BLE modes; lock-screen behavior
and pairing need physical validation. Route writes require an encrypted link.
Passport keeps pairing keys only in working memory; after a power cycle the
phone may need to pair again.

### Hardware acceptance

Keep the existing partition table and data; do not use full-chip erase. Before
flashing, identify the exact ESP32-C3 Passport USB device and take the applicable
data-preservation precautions. Check dark/bright legibility, coverage at all four rectangular edges,
screen refresh and button behavior on-device. For a bench-only phone substitute,
install Bleak in an isolated Python environment and run
`python tools/vice-grid-smoke.py` from the Mac after entering PHONE mode. Confirm
updates, six-second silence clearing the arrow, recovery with a fresh frame, and
disconnect clearing the screen. For the actual iPhone test, verify GPX import,
phone pairing, background/locked GPS behavior, stale handling, and reconnect.
Do not use the prototype as your only navigation source.
