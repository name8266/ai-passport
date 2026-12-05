<p align="right"><strong>简体中文</strong> · <a href="MAP_CONTEXT.md">English</a></p>

# Passport 附近路网

参考 MotoNav iOS 0.13.8 的 [路线准备与覆盖调度](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/MapFeeder.swift#L118-L195)。手机在路线预览准备初始图块，行驶时按位置换附近道路，缓存有上限。MotoNav 使用较高规格设备和地图块；Passport ESP32-C3 无 PSRAM，沿用现有加密 BLE 协议与矢量画法，优先发视野里对辨识路口有帮助的最多 12 段实际道路。高德实时导航给当前路名和下一个路名，先在手机端显示。没有数据时只画路线，不伪造道路、道路名或转向。

底图来自 [OpenFreeMap](https://openfreemap.org/quick_start/) / © OpenMapTiles / [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright)。不抓取、截图或缓存高德底图。用户打开路网功能才向 OpenFreeMap 请求瓦片，不发送高德 Key。路网只用于显示，不能用于确认道路准入或替代高德算路。验收先用公开测试坐标 34.845, 117.30（z14/x13530/y6498，不是用户的位置），再由用户自愿验证开启功能时的路线附近路网。公开瓦片不纳入仓库。

扩大视野后，手机会从**同一块**已下载的瓦片里挑选少量可见的真实建筑、住宅区、公园、水域和公共地标。只有轮廓能完整传输时才画色块，不用方框代替不规则区域或带空洞的地物。有来源名称时在手机显示；Passport 显示「校」「区」等中文分类标记，不把无名住宅区随意冠以小区名。覆盖范围不等同于高德。第三版协议每个加密导航帧最多附带四个区域三角形和三个地标记录；旧固件仍按原协议收路线和道路。

支持第四版协议的 Passport 还可以接收最多两个来自同一瓦片的真实地名。过长的名称按字符边界缩短；缺字或会盖住指引的名称不画在副屏上，手机保留来源全名。不会把高德搜索结果作为周边地标名称发送给副屏。
