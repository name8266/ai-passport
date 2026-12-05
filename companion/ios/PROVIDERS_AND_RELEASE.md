<p align="right">
  <a href="PROVIDERS_AND_RELEASE.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Map providers and release readiness

Vice Grid can run on the iPhone without pairing a Passport. The Bluetooth manager is not created on a clean launch. The Devices tab starts it only after an explicit opt-in; opting out does not delete the phone's trusted bond or stop the current route.

| Provider | Capability implemented here | Setup and availability |
| --- | --- | --- |
| Apple MapKit / Apple Maps | Place search and route preview inside Vice Grid; a separate, explicit handoff to Apple Maps for spoken guidance. It does not send Apple Maps navigation to Passport or to Vice Grid's Live Activity. | No user-supplied key. Requires Apple service coverage and connectivity. The default XcodeGen project does not embed AMap binary frameworks. |
| AMap iOS navigation SDK | Inside-app car guidance and optional local Passport display in SDK-enabled development builds. Do not treat this configuration as cleared for public distribution or in-vehicle use. | The iOS SDK is compiled into the app. The developer/authorized user enters their own iOS Key on that device. Keychain holds it; Vice Grid does not transmit the credential to its own server or to the accessory. |
| Future alternative in-app engine | Not implemented or presented as selectable. Assess turn semantics, rerouting, background guidance, regional coverage, privacy, and permitted use before integrating and claiming feature parity. | Do not load third-party SDK executables from keys, links, or downloaded packages at runtime. Use a versioned app integration. |

Apple documented the relevant APIs in [MapKit directions](https://developer.apple.com/documentation/mapkit/mkdirections) and [Maps handoff options](https://developer.apple.com/documentation/mapkit/launch-options-dictionary-keys).

## Bring your own key is not a licensing decision

No developer key belongs in either build. Account, key, bundled SDK, app distribution, and an external vehicle screen are different permission boundaries. AMap describes the normal unlicensed SDK key as for limited testing, with App Store distribution outside that scope; its [service terms, sections 3.4 and 4.5](https://lbs.amap.com/pages/terms/) separately address vehicle use and key ownership, and [its iOS key guide](https://lbs.amap.com/api/ios-navi-sdk/guide/create-project/get-key) requires matching this app's bundle identifier. Do not assume that a different key owner changes the app publisher's obligations. Do not ship or activate the AMap SDK in a public build without appropriate scope confirmed with AMap.

Do not use the development bundle to upload to an app store. Before a public build, verify the no-accessory/no-account onboarding, provider permissions and supported regions, actual device navigation and GPS freshness, App Privacy disclosures, App Review access/notes for optional hardware, map attribution, and any China-mainland ICP or map compliance required for the actual distribution plan. See [Apple App Review](https://developer.apple.com/app-store/review/guidelines/) and [regional availability metadata](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/). This checklist is not a guarantee of approval.

## Personal Xcode testing

For source-based testing without the vendor SDK, install Xcode and XcodeGen, then run `./make-personal-project.sh com.yourname.vicegrid` from this directory with an identifier you control. The generated `ViceGridPersonal.xcodeproj` keeps the widget ID under your app ID. Choose your own Team for **both** targets, enable automatic signing, and Run on your own developer-mode iPhone. Changing a bundle ID creates a separate app identity; do not expect Keychain data or an AMap key tied to another bundle ID to migrate. The helper generates a project only; it does not upload, distribute, select your team, or install anything. Apple's [Personal Team rules](https://developer.apple.com/help/account/basics/about-your-developer-account/) currently give seven-day provisioning.
