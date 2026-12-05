<p align="right">
  <strong>简体中文</strong> · <a href="PROVIDERS_AND_RELEASE.md">English</a>
</p>

# 地图服务与上架准备

不绑定 Passport 也能用手机。全新安装首次打开时不初始化蓝牙；只有在设备页主动连接后才启用。停用副屏不会清掉系统配对，也不会结束手机导航。

| 服务 | 已实现的能力 | 使用条件 |
| --- | --- | --- |
| Apple MapKit / Apple 地图 | App 内搜索和预览路线；用户点按钮后到 Apple 地图使用系统语音导航。不把 Apple 地图的导航指引转发到 Passport 或本 App 的实时活动。 | 不用输入 Key，需要所在区域服务覆盖及联网。默认 XcodeGen 工程不打包高德二进制 SDK。 |
| 高德 iOS 导航 SDK | 含 SDK 的开发构建支持 App 内汽车导航及可选副屏。不能把这项开发能力当作已获公开分发或车载授权。 | SDK 编译进 App，开发者或获许可的用户自己填写 iOS Key，只存本机钥匙串。本 App 不把 Key 发往自有服务器，也不发给副屏。 |
| 以后接入的其他 App 内导航引擎 | 未实现，不列在服务选择器。先验证转向语义、偏航重算、后台定位、区域覆盖和隐私。 | 不能把 Key 当作可运行的 SDK；新增 SDK 需要随合规的 App 版本集成。 |

参考 Apple 的 [MapKit 路线规划](https://developer.apple.com/documentation/mapkit/mkdirections)及 [打开 Apple 地图的选项](https://developer.apple.com/documentation/mapkit/launch-options-dictionary-keys)。

## 自带 Key 不替代发行授权

两套构建都不打包开发者自己的 Key。账号、Key、SDK、本 App 的公开分发和车载显示是不同的许可范围。高德的 [导航 SDK 使用说明](https://lbs.amap.com/api/ios-navi-sdk/summary/) 将未获许可的 Key 限于短期少量测试；[服务协议第 3.4、4.5 条](https://lbs.amap.com/pages/terms/) 另有车载使用、Key 归属要求，[iOS Key 说明](https://lbs.amap.com/api/ios-navi-sdk/guide/create-project/get-key) 要求匹配本 App 的 Bundle ID。不能仅凭不同的人填自己的 Key，就认定发布者免于授权。未向高德确认适用范围前，公开构建不要打包或启用高德 SDK。

公开发布前，验证无配件、免账号的首次流程，实际真机导航及定位时效，各服务许可与覆盖区域，隐私披露和 App Review 的配件演示说明，绘图归属与审图相关要求。若面向中国大陆，还应按实际发布范围确认 App 备案及地图合规材料。参见 [Apple 审核指南](https://developer.apple.com/app-store/review/guidelines/) 和 [地区上架信息](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/)。检查清单不等于已经具备上架资格。

## 用个人 Team 自签测试

在自己的 Mac 安装 Xcode 和 XcodeGen，在本目录执行 `./make-personal-project.sh com.yourname.vicegrid`，换成你自己控制的标识。打开生成的 `ViceGridPersonal.xcodeproj`，给主 App 和实时活动扩展都选自己的 Team、开启自动签名，然后在你自己的 iPhone 开发者模式下 Run。扩展标识随主 App 一起生成。不同 Bundle ID 属于不同 App，不能指望旧的钥匙串记录或绑定旧标识的高德 Key 自动迁移。脚本只生成工程，不选 Team、不安装、不上传。[Apple 个人 Team 规则](https://developer.apple.com/help/account/basics/about-your-developer-account/) 明确个人配置七天到期。这是源码测试方式，不是向公众分发的替代方案。
