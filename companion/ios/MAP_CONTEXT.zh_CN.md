<p align="right"><strong>简体中文</strong> · <a href="MAP_CONTEXT.md">English</a></p>

# Passport 附近路网

参考 MotoNav iOS 0.13.8 的 [路线准备与覆盖调度](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/MapFeeder.swift#L118-L195)。手机在路线预览准备初始图块，行驶时按位置换附近道路，缓存有上限。MotoNav 使用较高规格设备和地图块；Passport ESP32-C3 无 PSRAM，沿用现有加密 BLE 协议与矢量画法，优先发视野里对辨识路口有帮助的最多 12 段实际道路。高德实时导航给当前路名和下一个路名，先在手机端显示。没有数据时只画路线，不伪造道路、道路名或转向。

底图来自 [OpenFreeMap](https://openfreemap.org/quick_start/) / © OpenMapTiles / [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright)。不抓取、截图或缓存高德底图。用户打开路网功能才向 OpenFreeMap 请求瓦片，不发送高德 Key。路网只用于显示，不能用于确认道路准入或替代高德算路。验收先用公开测试坐标 34.845, 117.30（z14/x13530/y6498，不是用户的位置），再由用户自愿验证开启功能时的路线附近路网。公开瓦片不纳入仓库。
