<p align="right">
  <a href="HANDOFF.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Vice Grid development handoff

**Paused on 2026-12-05.** This is a development checkpoint, not a store release. Work lives on the `feature/gta-nav` branch. The stock `main` branch is not part of this handoff.

## What is running

- The last installed pair is the iPhone and Passport build from `aae975e`. Flash writing was limited to the existing factory app; the partition table and pairing survived. After the update, both the prior iPhone app and the new app connected to the Passport using the stored encrypted bond without re-pairing.
- A parked emulator route on the preceding `2a4e8e4` produced 5 minutes 43 seconds of observed uninterrupted frame delivery, including a road-context frame. Capture ended before natural arrival. This did **not** verify China-wide map coverage, background GPS, or actual screen FPS.
- The later changes on this branch are source and bench work only. The theme revision `0a7c846` compiled on iPhone with and without the vendor SDK, but its final ESP target build was intentionally stopped at the pause. `03e4581` is the last later, built but undeployed, firmware; do not substitute it for the theme revision. No theme, provider, optional-accessory, or Live Activity update after `aae975e` was installed on the physical devices before the pause.

## What the source checkpoint contains

| Area | Implementation and validation |
| --- | --- |
| Passport | Rectangular map, 7 zoom levels, bounded camera easing, seam-cleaned road strokes, simplified real map geometry and actual available OpenStreetMap names. Arrows and plain Chinese typography remain separate from the decorative phone illustration. RGB565 headless rendering verified the coast-inspired palette and named-map case; physical display and FPS on this latest revision are untested. |
| Bluetooth | Persistent pairing in its own NVS namespace. Protocol v4 adds at most two map labels to authenticated, bounded navigation frames; older receivers retain their existing route capability. The PhoneLink manager starts only after the user chooses to connect, or restores after previous opt-in. No accessory is required for phone-side navigation. |
| iPhone experience | Separate Navigation, Devices and Settings tabs. Original icon and idle coastal illustration. Search, route preview, and active navigation are distinct states. Latest development build including the icon and nested widget was signed and checked locally; not installed. |
| Maps | The default project omits the vendor SDK: Apple Maps search and preview work without entering a key, and spoken driving guidance is an explicit handoff to Apple Maps. That handoff is not synced to Passport or to this app's Live Activity. The SDK-enabled development variant has in-app AMap guidance and uses an independently entered iOS key saved in Keychain. No key or private SDK binary is committed. |
| Live Activity | Embedded Chinese WidgetKit extension shows direction, distance or pause/awaiting state, not full destinations or coordinates. Simulator proved the system Dynamic Island and lock-screen pause presentation using test data. No physical Island test or actual locked-screen navigation acceptance. iOS can defer a stale-state update while the process is suspended. |
| Simulation | AMap simulation pauses in the background and resumes when returning. It sends no old arrows to fill the gap. Real driving uses the SDK's background-location setting; real road / locked-screen behavior still needs device testing. |
| Source-based testing | `make-personal-project.sh` generated an independent app bundle ID and matching widget ID. The no-AMap build compiled for the iOS Simulator with AppIcon and the widget. This is not an App Store or TestFlight release. |

## Restart safely

1. Start with [map providers and release readiness](PROVIDERS_AND_RELEASE.md). From this directory, run `xcodegen generate --spec project.yml` for the normal source configuration, or `./make-personal-project.sh com.yourname.vicegrid` for an isolated Personal Team project. Start in a simulator; do not assume a different bundle ID can access an existing key or trust record. [AMap setup](AMAP_DRIVING.md) and [map context](MAP_CONTEXT.md) document the optional developer setup and datasets.
2. Review `main/gta/` for the Passport renderer, protocol and pairing code; `companion/ios/App/`, `Shared/` and `NavigationActivity/` for the phone, common theme and widget. Use the repo SDK 5.5.3 and `./tools/validate.sh --firmware` to create an exact app image before hardware testing. Some earlier checked builds reported a pre-existing unrelated bilingual README issue under `worldcam-site/`; do not treat that as a navigation failure or suppress it silently.
3. When hardware testing is approved, verify the saved device identity and physical partition table first. On the existing Passport, use **only the matching factory app image**. Do not use a generic merged image, repartition, erase NVS, or delete previous pairing to work around a problem. Use only sanitized status logs. Verify phone no-accessory launch, then optional encrypted linking, then a single parked runtime route for names and Live Activity.
4. Before a public release verify third-party SDK and external-screen permissions explicitly, the in-app usefulness of the public build, App Review and privacy notes, required regional documentation, and real road/lock-screen accuracy. A personal Xcode build or another person's key is not permission for public distribution.

## Scope on pause

No deploy, release, screenshot asset from the game, third-party SDK archive, personal route log, signing credential, or API key is part of this Git handoff. Personal device testing, store release, and further development are intentionally deferred.
