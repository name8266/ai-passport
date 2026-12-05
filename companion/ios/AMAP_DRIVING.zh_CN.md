<p align="right"><strong>简体中文</strong> · <a href="AMAP_DRIVING.md">English</a></p>

# 高德汽车导航试用

普通 iOS Key：`com.vicegrid.passport`，通过 App 内高德汽车导航页输入，保存在本机钥匙串。不要把 Key 提交到仓库、发到聊天或放在构建日志。必须先阅读并同意 App 内高德 SDK 隐私说明；可在同一页撤回并清除本机 Key。

接入官方 AMapNavi 11.3.300、AMapFoundation 1.9.5 与 AMapSearch 9.8.1。运行 XcodeGen 后，再使用项目的 Podfile 生成工作区。已有官方本地 SDK 的开发者亦可按高德手动安装指引链接，运行真机 iOS 构建。未经设置的普通构建可用于测试蓝牙，但不能启用高德。

首次应在停稳后验证：高德搜索 → 规划与预览 → **明确标注的高德模拟导航** → 副屏的右转/左转和余程；再用实际 iPhone 的位置进行驾驶模式、偏航和锁屏联调。复杂转向不强行简化成左转或右转；在手机看原始指引。汽车路线不适用于核实摩托通行。不接受 GPX 作为常规入口。

- [官方 iOS 导航 SDK](https://lbs.amap.com/api/ios-navi-sdk/summary)
- [汽车算路](https://lbs.amap.com/api/ios-navi-sdk/guide/route-plan/drive-route-plan/)
- [实时数据用于 HUD 与智能硬件](https://lbs.amap.com/api/ios-navi-sdk/guide/navigation-map/navi-info)
- [隐私合规](https://lbs.amap.com/api/ios-navi-sdk/guide/create-project/ios-navi-privacy)

### 手机界面与实时活动

导航、Passport 设备和设置分开。系统允许实时活动时，开始导航会上岛并显示在锁屏。只显示下一条指引、距离和新鲜状态，不包含目的地、道路名或坐标，不把旧指引当作实时位置。

模拟导航切到后台会暂停，回前台后继续，副屏和实时活动不保留旧箭头。实时导航启用高德后台定位；锁屏和蓝牙表现仍需用真实路线验收。不借音乐或无关后台服务让模拟强行常驻。
