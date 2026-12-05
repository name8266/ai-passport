<p align="right"><a href="MAP_CONTEXT.zh_CN.md">简体中文</a> · <strong>English</strong></p>

# Local street context

Influenced by [MotoNav's route and tile coverage flow](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/MapFeeder.swift#L118-L195). The iPhone prepares initial street data during preview, updates tile coverage as the vehicle moves, and limits its in-memory cache. The Passport draws at most twelve nearby road segments with route and junction symbols rather than copying the reference project's raster pipeline. Street names appear on the iPhone. If the tile is unavailable, no false streets are drawn.

Data attribution: [OpenFreeMap](https://openfreemap.org/quick_start/), © OpenMapTiles, [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright). Fetching begins only after a separate opt-in. Tile indices can reveal an approximate area; the AMap key is never sent to the tile server. Streets are display context, not a routing or road-access judgment. Do not copy AMap base tiles. Use the public z14/x13530/y6498 fixture for a repeatable test, not customer coordinates.
