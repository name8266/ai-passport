<p align="right"><strong>简体中文</strong> · <a href="ROUTING.md">English</a></p>

# Vice Grid：目的地导航开发联调

正常流程是搜索目的地，选中地点，开始摩托导航。手机定位持续计算剩余距离和当前转向，Passport 只收矢量线段和转向。偏航由多次独立、精度合格的定位确认；定位过期或算路失败时，清除旧转向，不拿旧路线继续指路。GPX 功能收在开发测试工具里，不是导航入口。

## 按配置启用算路

默认构建不连接任何算路服务器。只在私有测试配置中，将 `ViceGridPrivateMotorcycleRouteURL` 作为 String 加到 iOS App 的 Info.plist（或 XcodeGen 的本地配置覆盖）并指向已授权的 HTTPS `/route` 端点。不要提交私有域名、凭据或真实起终点。客户端向端点发送当前起点与目的地，拒绝重定向；不回退到汽车线路。Apple 地图负责地点搜索，与算路端点分开。开发者须在区域路测前核验坐标对齐和来源授权。

接口目前用 Valhalla 的 motorcycle 成本模型。避高速参数是偏好，不等于禁行保证。缺少可靠的禁限行数据，或遇到副屏不能表达的环岛、掉头等指令，不能把这条路线当成已验证的骑行导航。公共 demo 不作为 App 的上线后端。不记录真实路线用作遥测。

## 可重复检查

在 Mac 运行下面三组独立测试；这些是合成定位或公开接口结构回放，不是真机或上路证据。

```sh
cd companion/ios
swiftc App/RidePlanning.swift Tests/RidePlanningReplay.swift -o /tmp/vicegrid-state && /tmp/vicegrid-state
swiftc App/RidePlanning.swift App/ValhallaMotorcycleRouter.swift Tests/ValhallaRouteFixture.swift -o /tmp/vicegrid-valhalla && /tmp/vicegrid-valhalla
swiftc App/RidePlanning.swift App/Route.swift App/RoadLayer.swift App/Wire.swift Tests/DestinationGPSReplay.swift -o /tmp/vicegrid-gps && /tmp/vicegrid-gps
```

真正的验收还需要：已核实限行和禁入规则的路线，与实际位置和现场路牌对照；真实 iPhone 的点位、转向和偏航；锁屏、断连和恢复；Passport 重启后安全重连。停稳再操作，不把实验版当作唯一导航手段。
