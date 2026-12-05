<p align="right"><strong>简体中文</strong> · <a href="MOTONAV_REFERENCE.md">English</a></p>

# MotoNav 源码对照与 Passport 取舍

参考版本：[公开镜像的 iOS 0.13.8 快照](https://github.com/feyakit/MotoNav/tree/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8)。这里核对的是行为和接口，不搬运源码、素材、Key 或内部网页请求，不能代表作者未公开版本。

| 环节 | MotoNav 参考实现 | Passport 的落点 |
| --- | --- | --- |
| 正常入口 | [高德地点提示](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/SearchService.swift#L42-L73)，[预览、选路线、启动](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/ContentView.swift#L216-L244)；不要求路线文件 | 保留“选地点→规划与预览→开始”三段。分开请求定位用于预览与持续导航。当前只提供一条路线，不伪造备选。 |
| 路线引擎 | [普通入口明确调用 iOS 高德驾车规划](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/NaviBridge.swift#L265-L285)；[开始用 SDK 的 GPS 导航](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/NaviBridge.swift#L344-L372)。[分享导入](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/AmapShare.swift#L75-L107)可读取摩托路线作为参考，然后挑沿线途经点重算；[Android 也显式把摩托分享交给驾车规划](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/android/app/src/main/java/com/example/motonav/ShareRouting.kt#L11-L26)。 | 不把驾车算路冒充摩托，也不依赖非公开网页接口。选用经过许可和路段验证的摩托提供商，再开真实导航。 |
| 行驶中 | [SDK 回调提供偏航、剩余距离、指令，路线变化才重推路线](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/NaviBridge.swift#L1007-L1079)。 | 手机重新算路，网络、GPS或蓝牙失效时清旧指令。实测包括一次故意错过路口和一次链路恢复。 |
| 屏幕 | [低速稳车头方向、按运动情况前移地图覆盖](https://github.com/feyakit/MotoNav/blob/3b37e44cc7b2e2fe72f7c8a134beb7e8f73383f8/ios/MotoNav/MapFeeder.swift#L156-L195)。手机准备底图与局部图块，圆屏读导航状态/UI。 | 保留矩形图面。优先适配低速稳航向、前视视野和转弯提示不遮地图；ESP32-C3 无 PSRAM，不照搬圆屏的双缓冲或大图块做法。 |

没有高德摩托 SDK 授权时，公开的算路预览与导航回调不是一回事。[高德官方摩托算路说明](https://lbs.amap.com/api/ios-navi-sdk/guide/route-plan/motorcycle-route-plan)将摩托路线与普通驾车区分，并要求专项开通。当前私有 Valhalla 适配器仅验证技术链路，不宣布当地限行数据可靠。地图缓存也不等于离线算路或绕路能力。
