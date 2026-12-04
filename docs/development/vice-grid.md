<p align="right"><a href="vice-grid.zh_CN.md">简体中文</a> · <strong>English</strong></p>

# Vice Grid: AI Passport navigation prototype

The `feature/gta-nav` firmware boots directly into an original, portrait-format
minimap inspired by game HUDs. It replays a fictional 605 m street route at a
simulated 36 km/h and shows the next maneuver, remaining turn distance and
total route distance. The simulation is always labeled **SIM**; it does not
read GPS, connect to a phone, start radios, or provide real navigation.

| Button | Action |
| --- | --- |
| Up / down | Zoom in / out, three levels |
| OK | Pause or resume; at the finish, replay |
| Hold OK | Restart the simulation without changing zoom |

The screen uses the official Passport BSP and LVGL. The app owns the display
objects for its lifetime, with a single LVGL timer; button callbacks only post
queue events. Streets and paths are vectors and use no full-frame bitmap or
imported game art. ESP-IDF 5.5.3 and the existing partition layout are unchanged.
Disable `CONFIG_PASSPORT_GTA_NAV` using the “Passport application” menu to build
the original reference demo instead. In the independent gate this option
defaults to on for the current branch.

Use the repository validation gate before device testing. On the device, check
the boot screen, all three buttons, replay after a finish, readability on the
rounded panel, and sustained refresh without errors. Real phone navigation is a
separate next step; test locked-screen updates, disconnect indicators, and stale
data handling before any road use.
