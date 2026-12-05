import CoreLocation
import SwiftUI

struct CarDrivePanel: View {
    @ObservedObject var model: CarDriveModel
    @State private var query = ""
    @State private var key = ""
    @State private var privacyPrompt = false
    @State private var streetPrompt = false
    var body: some View {
        Section("汽车导航 · 高德") {
            if !model.available {
                Text("本构建未包含高德官方导航 SDK。").foregroundStyle(.secondary)
            } else if !model.consent {
                Text("启用前请阅读高德 SDK 隐私说明。未同意时 App 不启动高德 SDK。")
                Link("高德开放平台隐私权政策", destination: model.privacyURL)
                Button("查看并确认高德 SDK 隐私说明") { privacyPrompt = true }
            } else if !model.hasKey {
                SecureField("在本机输入高德 iOS Key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("保存到 iPhone 钥匙串") { if model.setKey(key) { key = "" } }
                    .disabled(key.isEmpty)
                Text("不用把 Key 发到聊天。此 Key 仅绑定当前 App。").font(.caption)
            } else {
                TextField("城市 + 汽车目的地", text: $query)
                    .submitLabel(.search).onSubmit { model.search(query) }
                    .disabled(model.driving || model.phase == .planning)
                Button(model.busySearch ? "搜索中…" : "搜索目的地") { model.search(query) }
                    .disabled(query.isEmpty || model.busySearch || model.driving || model.phase == .planning)
                ForEach(model.places) { place in
                    Button { model.choose(place) } label: {
                        VStack(alignment: .leading) {
                            Text(place.name)
                            if !place.address.isEmpty { Text(place.address).font(.caption) }
                        }
                    }
                }
                if let chosen = model.selected { Text("目的地：\(chosen.name)") }
                switch model.phase {
                case .idle:
                    if model.selected != nil { Button("规划汽车路线") { model.plan() } }
                case .preview:
                    if model.routePoints.count >= 2 { CarRouteSchematic(points: model.routePoints).frame(height: 168) }
                    Button("开始实时汽车导航") { model.start(simulation: false) }
                    Button("使用高德模拟导航（非真实位置）") { model.start(simulation: true) }
                    Button("取消这条路线", role: .cancel) { model.stop() }
                default:
                    Button("取消或停止", role: .destructive) { model.stop() }
                }
                if !model.currentRoad.isEmpty { Text("当前："+model.currentRoad).font(.caption) }
                if !model.nextRoad.isEmpty { Text("下一路口："+model.nextRoad).font(.headline) }
                if model.streetsEnabled {
                    Text(model.streetStatus).font(.caption)
                    Link("道路数据：OpenStreetMap · OpenMapTiles · OpenFreeMap",
                         destination: URL(string:"https://www.openstreetmap.org/copyright")!)
                    Button("关闭周边路网") { model.setStreetContext(false) }
                } else {
                    Button("启用真实道路底图") { streetPrompt = true }
                }
                if model.remaining > 0 { Text("剩余 \(model.remaining) 米").font(.caption) }
                DisclosureGroup("高德隐私与 Key") {
                    Link("高德开放平台隐私权政策", destination: model.privacyURL)
                    Button("撤回高德 SDK 授权", role: .destructive) { model.revokeSDK() }
                    Button("清除本机 Key", role: .destructive) { model.removeKey() }
                }
                Text("这里只规划汽车路线，不判断摩托车禁行。").font(.caption).foregroundStyle(.secondary)
            }
            Text(model.message).font(.caption)
        }
        .alert("启用周边道路", isPresented: $streetPrompt) {
            Button("启用") { model.setStreetContext(true) }
            Button("取消", role:.cancel) {}
        } message: {
            Text("手机会向 OpenFreeMap 请求路线附近地图块，服务商会看到地图块编号，可推断大致地区。不会发送高德 Key；道路只用于显示，不参与高德算路。")
        }
        .confirmationDialog("高德 SDK 隐私说明", isPresented: $privacyPrompt, titleVisibility: .visible) {
            Button("同意并启用高德 SDK") { model.allowSDK() }
            Button("不同意", role: .cancel) {}
        } message: {
            Text("高德软件有限公司的 iOS 导航 SDK 和搜索 SDK 用于地点搜索、定位、汽车算路和转向。使用时会向高德处理你输入的地点、定位和设备相关信息。请先阅读上方隐私政策；你可在 App 内撤回。配对后的 Passport 仅接收本地导航指引。")
        }
    }
}

private struct CarRouteSchematic: View {
    let points: [CLLocationCoordinate2D]
    var body: some View {
        Canvas { context, size in
            guard points.count >= 2, size.width > 16, size.height > 16, let origin = points.first else { return }
            let local = points.map { Route.project($0, from: origin) }
            let xs = local.map(\.x), ys = local.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return }
            let scale = min((size.width - 16) / max(maxX-minX,1), (size.height - 16) / max(maxY-minY,1))
            let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
            let projected = local.map { CGPoint(x: size.width/2 + ($0.x-cx)*scale, y: size.height/2 + ($0.y-cy)*scale) }
            var path = Path(); path.addLines(projected)
            context.stroke(path, with: .color(.purple), style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
        .background(.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("汽车路线示意图，不含地图底图")
    }
}
