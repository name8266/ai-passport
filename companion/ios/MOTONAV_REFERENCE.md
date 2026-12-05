<p align="right"><a href="MOTONAV_REFERENCE.zh_CN.md">简体中文</a> · <strong>English</strong></p>

# MotoNav reference audit

The audited reference is [the public iOS 0.13.8 snapshot](https://github.com/feyakit/MotoNav/tree/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8). The app uses destination search, route preview and selection, then starts AMap GPS navigation. Built-in route planning in that snapshot uses the ordinary driving SDK. Motorcycle share links can inform route points, but the app recalculates through driving in that path; a share workflow is not evidence of licensed motorcycle rerouting.

The phone owns navigation state and sends it to the small display. The reference holds the last stable heading at low speed and looks ahead while moving. For Passport, adapt those behaviors to a full rectangular display with a bounded vector transfer, not the reference’s graphics assets, source, private web calls, keys, or large raster buffers. Use official providers and verify the configured routing mode separately.
