<p align="right"><a href="ROUTING.zh_CN.md">简体中文</a> · <strong>English</strong></p>

# Destination-first routing development

The test app has a destination selection, route preview, and explicit navigation start. GPX is a development fixture, not a normal workflow. A phone-side matcher can reject weak and stale fixes, clear old cues, and request one reroute after consistent deviation.

The experimental motorcycle adapter is disabled by default. A private, authorized HTTPS route endpoint is configured separately via the ViceGridPrivateMotorcycleRouteURL Info.plist key. Do not commit private endpoints, credentials, or customer locations. A public demo is not an app production backend. Road access and local restrictions need independent validation. The automotive AMap mode is documented separately.

Tests under Tests exercise provider results, GPS replay, a missed turn, guidance recovery, and stale clearing. Those tests are not substitutes for real iPhone location, lock screen, actual roads, and Passport verification.
