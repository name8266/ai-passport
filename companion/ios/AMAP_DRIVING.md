<p align="right"><a href="AMAP_DRIVING.zh_CN.md">简体中文</a> · <strong>English</strong></p>

# AMap driving navigation beta

The ordinary iOS Key is bound to com.vicegrid.passport. Enter it only in Vice Grid on the iPhone. It is stored in the device’s Keychain, not the repository. The app requires explicit consent for the AMap SDK and provides a way to withdraw it or remove the local key.

Run XcodeGen and use the project Podfile to create the iOS workspace. The pinned dependencies are the official AMapNavi, AMapFoundation, and AMapSearch packages. A standalone build without the SDK can test BLE but cannot use AMap.

While parked, test search, route preview, the clearly labeled AMap simulation, and Passport turn and remaining-distance updates. A separate real-device test is required for actual GPS, a missed turn, and screen lock. Unrepresentable junctions do not emit a misleading left or right arrow. Driving mode does not establish motorcycle access.

See [AMap iOS Navigation SDK](https://lbs.amap.com/api/ios-navi-sdk/summary) and [SDK privacy requirements](https://lbs.amap.com/api/ios-navi-sdk/guide/create-project/ios-navi-privacy).

### Phone app and Live Activity

Navigation, Passport controls, and Settings are separate. Navigation starts a Live Activity when the system permits it. Its state contains only the next maneuver, distance, and freshness. It does not include the destination, street name, or coordinates, and it never turns an old instruction into live GPS.

An emulator session pauses when the app goes to the background and resumes after returning. Its display and Live Activity clear the old maneuver while paused. Real navigation starts the SDK's background-location mode; its lock-screen and Bluetooth behavior still requires an on-device real-route check. No background audio or other unrelated service is used to keep simulation running.
