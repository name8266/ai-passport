import CoreLocation
import SwiftUI

/// The navigation tab owns the trip flow. Hardware setup and map preferences
/// live outside this screen.
struct NavigationHome: View {
    @ObservedObject var model: CarDriveModel
    @ObservedObject var link: PhoneLink
    let openSettings: () -> Void
    var openDevice: (() -> Void)? = nil

    @State private var query = ""
    @State private var showingOverview = false
    @State private var confirmingStop = false
    @FocusState private var editingDestination: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var readyToSearch: Bool { model.available && model.consent && model.hasKey }
    private var localMap: Snapshot? { model.driving ? model.livePresentation : nil }
    private var setupMessage: String {
        if !model.available { return "当前版本未集成高德导航组件。" }
        if !model.consent { return "阅读并同意高德隐私说明后，才可搜索地点和规划路线。" }
        return "在设置里添加高德 iOS Key 后，就可以搜索和规划路线。"
    }
    private var tripStatus: String {
        switch model.phase {
        case .idle: return "准备出发"
        case .waitingGPS: return "等待定位"
        case .planning: return "正在算路"
        case .preview: return "路线预览"
        case .navigating: return model.simulating ? "模拟导航" : "汽车导航"
        case .rerouting: return "正在重算"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                masthead
                if !editingDestination || model.phase != .idle {
                    visual
                }
                switch model.phase {
                case .idle:
                    if readyToSearch { destination }
                    else { setup }
                case .waitingGPS, .planning:
                    calculating
                case .preview:
                    preview
                case .navigating, .rerouting:
                    trip
                }
                if !editingDestination, !model.nearbyMapNames.isEmpty,
                   model.phase == .preview || model.driving {
                    nearby
                }
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .background(NavInk.background.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showingOverview) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("路线示意 · 不含完整底图")
                        .font(.subheadline)
                        .foregroundStyle(NavInk.secondary)
                    if model.routePoints.count >= 2 {
                        RouteOverviewCanvas(points: model.routePoints)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Text("这条路线已结束。").foregroundStyle(NavInk.secondary)
                    }
                }
                .padding(20)
                .background(NavInk.background.ignoresSafeArea())
                .navigationTitle("路线全览")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showingOverview = false }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
        .confirmationDialog("要结束当前导航吗？", isPresented: $confirmingStop, titleVisibility: .visible) {
            Button(model.simulating ? "结束模拟" : "结束导航", role: .destructive) { model.stop() }
            Button("继续", role: .cancel) {}
        }
        .onChange(of: model.phase) { _, next in
            if next != .idle { editingDestination = false }
            if next == .idle { showingOverview = false }
        }
    }

    private var masthead: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center) { brand; Spacer(minLength: 12); peer }
            VStack(alignment: .leading, spacing: 8) { brand; peer }
        }
    }

    private var brand: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Text("VICE GRID")
                    .font(.system(.subheadline, design:.serif).weight(.black).italic())
                    .tracking(1.5).foregroundStyle(NavInk.route)
                VStack(spacing:3) {
                    Capsule().fill(NavInk.live).frame(width:19,height:1.5)
                    Capsule().fill(ViceAtmosphere.coral).frame(width:13,height:1)
                }
            }
            .accessibilityHidden(true)
            Text("导航")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(NavInk.primary)
                .accessibilityAddTraits(.isHeader)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var peer: some View {
        if let openDevice {
            Button(action: openDevice) { peerBadge }
                .buttonStyle(.plain)
                .accessibilityHint("打开设备页")
        } else {
            peerBadge
        }
    }

    private var peerBadge: some View {
        Label(link.ready ? "副屏已连接" : "副屏未连接",
              systemImage: link.ready ? "checkmark.circle.fill" : "rectangle.connected.to.line.below")
            .font(.caption.weight(.semibold))
            .foregroundStyle(link.ready ? NavInk.live : NavInk.secondary)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(NavInk.panel, in: Capsule())
            .overlay { Capsule().strokeBorder(NavInk.rule, lineWidth: 1) }
            .fixedSize()
            .accessibilityLabel(link.ready ? "Passport 副屏已连接" : "Passport 副屏未连接，仍可在手机规划路线")
    }

    private var visual: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if model.routePoints.count >= 2, model.phase != .idle {
                    if let localMap {
                        LiveRoadSketch(frame: localMap)
                    } else {
                        RouteSketch(points: model.routePoints)
                    }
                    VStack {
                        HStack(alignment: .top) {
                            visualTag(localMap == nil ? "路线示意" : model.simulating ? "模拟行进" : "行进视图")
                            Spacer(minLength: 4)
                            Button { showingOverview = true } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(NavInk.primary)
                                    .frame(width: 44, height: 44)
                                    .background(NavInk.panel, in: Circle())
                                    .overlay { Circle().strokeBorder(NavInk.rule) }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("展开路线")
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                } else {
                    ViceCoastArtwork()
                    VStack {
                        HStack { visualTag(tripStatus); Spacer() }
                        Spacer(minLength: 0)
                        HStack {
                            Spacer()
                            Text("汽车路线")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(NavInk.secondary)
                        }
                    }
                    .padding(15)
                }
            }
            .frame(height: typeSize.isAccessibilitySize ? 224 : 216)
            if model.routePoints.count >= 2, model.phase != .idle, localMap == nil {
                HStack(spacing: 9) {
                    Circle().strokeBorder(NavInk.secondary, lineWidth: 2).frame(width: 8, height: 8)
                    Text("起点")
                    Spacer()
                    Circle().fill(NavInk.route).frame(width: 8, height: 8)
                    Text("终点")
                }
                .font(.caption)
                .foregroundStyle(NavInk.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .background(NavInk.surface)
        .clipShape(.rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(NavInk.rule, lineWidth: 1) }
    }

    private func visualTag(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(NavInk.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(NavInk.panel, in: .rect(cornerRadius: 7))
            .accessibilityHidden(true)
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("要去哪里？")
                .font(.title2.weight(.bold))
                .foregroundStyle(NavInk.primary)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.headline)
                    .foregroundStyle(NavInk.secondary)
                    .accessibilityHidden(true)
                TextField("城市、地名或地址", text: $query)
                    .foregroundStyle(NavInk.primary)
                    .focused($editingDestination)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit(search)
                    .accessibilityLabel("搜索目的地")
                if !query.isEmpty {
                    Button {
                        model.resetDestination()
                        query = ""
                        editingDestination = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(NavInk.secondary)
                            .frame(width: 34, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索内容")
                }
                Button(action: search) {
                    if model.busySearch {
                        ProgressView().tint(NavInk.ink)
                            .padding(.horizontal, 13)
                            .frame(minHeight: 44)
                    } else {
                        Text("搜索").font(.subheadline.weight(.bold))
                            .padding(.horizontal, 13)
                            .frame(minHeight: 44)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(NavInk.ink)
                .background(searchable ? NavInk.route : NavInk.secondary, in: .rect(cornerRadius: 9))
                .disabled(!searchable || model.busySearch)
                .accessibilityLabel(model.busySearch ? "正在搜索" : "搜索")
            }
            .padding(.leading, 13)
            .padding(.trailing, 5)
            .padding(.vertical, 5)
            .background(NavInk.panel, in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(editingDestination ? NavInk.route : NavInk.rule, lineWidth: 1)
                    .allowsHitTesting(false)
            }

            if !model.places.isEmpty {
                resultList
            } else if model.busySearch {
                Text("正在查找目的地…")
                    .font(.footnote)
                    .foregroundStyle(NavInk.secondary)
            } else if let selected = model.selected {
                Text(model.message)
                    .font(.footnote)
                    .foregroundStyle(NavInk.secondary)
                if !editingDestination {
                    secondary("为\(selected.name)规划路线", icon: "map") { model.plan() }
                }
            } else {
                Text(model.message == "输入城市和目的地" ? "加上城市名，更容易找到同名地点。" : model.message)
                    .font(.footnote)
                    .foregroundStyle(NavInk.secondary)
            }
        }
    }

    private var resultList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("搜索结果")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NavInk.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 12)
            ForEach(model.places) { place in
                Button {
                    editingDestination = false
                    query = place.name
                    model.choose(place)
                    model.plan()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(NavInk.route)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(place.name).font(.body.weight(.semibold))
                                .foregroundStyle(NavInk.primary)
                            if !place.address.isEmpty {
                                Text(place.address).font(.caption)
                                    .foregroundStyle(NavInk.secondary)
                            }
                        }
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(NavInk.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("选择为目的地并规划路线")
                if place.id != model.places.last?.id {
                    Divider().overlay(NavInk.rule).padding(.leading, 52)
                }
            }
        }
        .background(NavInk.panel, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(NavInk.rule).allowsHitTesting(false) }
    }

    private var setup: some View {
        surface {
            Label("设置导航", systemImage: "signpost.right.and.left")
                .font(.title3.weight(.bold))
                .foregroundStyle(NavInk.primary)
            Text(setupMessage)
                .font(.subheadline)
                .foregroundStyle(NavInk.secondary)
            primary("前往设置", icon: "arrow.right", action: openSettings)
        }
    }

    private var calculating: some View {
        surface {
            Label(tripStatus, systemImage: model.phase == .waitingGPS ? "location" : "point.topleft.down.to.point.bottomright.curvepath")
                .font(.title3.weight(.bold))
                .foregroundStyle(NavInk.primary)
            if let name = model.selected?.name {
                Text(name).font(.headline).foregroundStyle(NavInk.primary)
            }
            HStack {
                ProgressView().tint(NavInk.route)
                Text(model.message).font(.subheadline).foregroundStyle(NavInk.secondary)
            }
            secondary("取消", icon: "xmark") { model.stop() }
        }
    }

    private var preview: some View {
        surface {
            Text(model.selected?.name ?? "目的地")
                .font(.title2.weight(.bold))
                .foregroundStyle(NavInk.primary)
                .accessibilityAddTraits(.isHeader)
            if let address = model.selected?.address, !address.isEmpty {
                Text(address).font(.subheadline).foregroundStyle(NavInk.secondary)
            }
            HStack {
                Label("汽车路线", systemImage: "car.side")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NavInk.secondary)
                Spacer()
                if model.remaining > 0 {
                    Text(distance(model.remaining))
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(NavInk.primary)
                }
            }
            primary("开始导航", icon: "location.north.fill") { model.start(simulation: false) }
            if model.message != "汽车路线已规划，请预览后再开始。" {
                Text(model.message).font(.footnote).foregroundStyle(NavInk.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { simulationAction; cancelPreview }
                VStack(spacing: 8) { simulationAction; cancelPreview }
            }
            Text("模拟供停车测试，切到后台会暂停。")
                .font(.caption)
                .foregroundStyle(NavInk.secondary)
            Text("仅汽车路线，不判断摩托车禁行。")
                .font(.caption)
                .foregroundStyle(NavInk.secondary)
        }
    }

    private var simulationAction: some View {
        secondary("模拟路线", icon: "play.circle") { model.start(simulation: true) }
            .accessibilityHint("演示路线，不使用实时位置")
    }

    private var cancelPreview: some View {
        secondary("更换目的地", icon: "magnifyingglass") {
            model.resetDestination()
            query = ""
            editingDestination = true
        }
    }

    private var trip: some View {
        surface {
            Text(tripStatus)
                .font(.caption.weight(.semibold))
                .foregroundStyle(model.simulating ? NavInk.route : NavInk.live)
                .accessibilityHidden(true)
            Text(model.message)
                .font(.title3.weight(.bold))
                .foregroundStyle(NavInk.primary)
                .accessibilityAddTraits(.isHeader)
            if model.remaining > 0 || model.selected != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if model.remaining > 0 {
                        Label("剩余 \(distance(model.remaining))", systemImage: "flag.checkered")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(NavInk.primary)
                    }
                    if let name = model.selected?.name {
                        Text(name).font(.footnote).foregroundStyle(NavInk.secondary)
                    }
                }
            }
            if !model.currentRoad.isEmpty || !model.nextRoad.isEmpty {
                Divider().overlay(NavInk.rule)
                VStack(alignment: .leading, spacing: 5) {
                    if !model.currentRoad.isEmpty {
                        Text("当前 · \(model.currentRoad)")
                    }
                    if !model.nextRoad.isEmpty {
                        Text("下一路段 · \(model.nextRoad)")
                    }
                }
                .font(.footnote)
                .foregroundStyle(NavInk.secondary)
            }
            secondary(model.simulating ? "结束模拟" : "结束导航", icon: "stop.circle") { confirmingStop = true }
        }
    }

    private var nearby: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.nearbyMapNames, id: \.self) { name in
                    Text(name).font(.footnote).foregroundStyle(NavInk.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 9)
        } label: {
            Label("周边地名", systemImage: "mappin.and.ellipse")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(NavInk.primary)
        }
        .tint(NavInk.route)
        .padding(16)
        .background(NavInk.panel, in: .rect(cornerRadius: 15))
        .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(NavInk.rule).allowsHitTesting(false) }
    }

    private var searchable: Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return !term.isEmpty && term.count <= 120
    }
    private func search() {
        guard searchable, !model.busySearch else { return }
        editingDestination = false
        model.search(query)
    }

    private func primary(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.body.weight(.bold))
                .foregroundStyle(NavInk.ink)
                .frame(maxWidth: .infinity, minHeight: 49)
                .padding(.horizontal, 12)
                .background(NavInk.route, in: .rect(cornerRadius: 11))
        }
        .buttonStyle(.plain)
    }

    private func secondary(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(NavInk.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 10)
                .background(NavInk.surface, in: .rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(NavInk.rule).allowsHitTesting(false) }
        }
        .buttonStyle(.plain)
    }

    private func surface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NavInk.panel, in: .rect(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(NavInk.rule).allowsHitTesting(false) }
    }

    private func distance(_ meters: Int) -> String {
        if meters < 1000 { return "\(meters) 米" }
        return "\((Double(meters) / 1000).formatted(.number.precision(.fractionLength(0...1)))) 公里"
    }
}

private struct RouteSketch: View {
    let points: [CLLocationCoordinate2D]

    var body: some View {
        Canvas { context, size in
            guard let reference = points.first, points.count >= 2,
                  size.width > 78, size.height > 64 else { return }
            let strideBy = max(1, points.count / 1400)
            var local: [Vec] = stride(from: 0, to: points.count, by: strideBy).map { Route.project(points[$0], from: reference) }
            if (points.count-1) % strideBy != 0, let last = points.last {
                local.append(Route.project(last, from: reference))
            }
            guard let first = local.first else { return }
            let bounds = local.reduce((minX:first.x,minY:first.y,maxX:first.x,maxY:first.y)) { b,p in
                (min(b.minX,p.x),min(b.minY,p.y),max(b.maxX,p.x),max(b.maxY,p.y))
            }
            let scale = min((size.width-66)/max(1,bounds.maxX-bounds.minX),
                            (size.height-72)/max(1,bounds.maxY-bounds.minY))
            let cx = (bounds.minX+bounds.maxX)/2, cy = (bounds.minY+bounds.maxY)/2
            let projected = local.map { CGPoint(x:size.width/2+($0.x-cx)*scale,
                                                  y:size.height/2+8+($0.y-cy)*scale) }
            var line = Path()
            line.addLines(projected)
            context.stroke(line, with: .color(NavInk.ink), style: .init(lineWidth: 8, lineCap: .round, lineJoin: .round))
            context.stroke(line, with: .color(NavInk.route), style: .init(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            if let a = projected.first, let b = projected.last {
                let start = Path(ellipseIn: CGRect(x:a.x-4,y:a.y-4,width:8,height:8))
                context.fill(start, with: .color(NavInk.primary))
                let end = Path(ellipseIn: CGRect(x:b.x-5,y:b.y-5,width:10,height:10))
                context.fill(end, with: .color(NavInk.ink))
                context.stroke(end, with: .color(NavInk.route), lineWidth: 2.5)
            }
        }
        .background(NavInk.surface)
        .clipShape(.rect(cornerRadius: 14))
        .accessibilityLabel("高德汽车路线示意，不包含完整地图")
    }
}

private enum NavInk {
    static let background = ViceAtmosphere.ink
    static let surface = ViceAtmosphere.map
    static let panel = ViceAtmosphere.panel
    static let rule = ViceAtmosphere.line
    static let primary = ViceAtmosphere.text
    static let secondary = ViceAtmosphere.mutedText
    static let route = ViceAtmosphere.route
    static let live = ViceAtmosphere.mint
    static let ink = ViceAtmosphere.shadow
}

/// Only uses an accepted navigation frame from the model. Shapes, landmarks,
/// and nearby roads are optional; the position and route are never guessed.
private struct LiveRoadSketch: View {
    let frame: Snapshot
    var body: some View {
        Canvas { context, size in
            guard size.width > 100, size.height > 80 else { return }
            let heading = frame.course * .pi / 180
            let s = sin(heading), c = cos(heading)
            let scale = min(size.width / 390, size.height / 245)
            let rider = CGPoint(x: size.width / 2, y: size.height * 0.73)
            func map(_ coord: Vec) -> CGPoint {
                .init(x:rider.x + (coord.x*c + coord.y*s)*scale,
                      y:rider.y + (-coord.x*s + coord.y*c)*scale)
            }
            for f in frame.mapFeatures where f.kind.isArea && f.points.count == 3 {
                var fill = Path()
                fill.addLines(f.points.map(map)); fill.closeSubpath()
                let color: Color
                switch f.kind {
                case .park: color = ViceAtmosphere.park
                case .water: color = ViceAtmosphere.water
                case .residential: color = ViceAtmosphere.residence
                default: color = ViceAtmosphere.building
                }
                context.fill(fill, with: .color(color.opacity(0.72)))
            }
            var roads = Path()
            for road in frame.streets {
                roads.move(to: map(road.a))
                roads.addLine(to: map(road.b))
            }
            context.stroke(roads, with: .color(ViceAtmosphere.roadCasing), style: .init(lineWidth: 5.5, lineCap: .round))
            context.stroke(roads, with: .color(ViceAtmosphere.roadCore),
                           style: .init(lineWidth: 2, lineCap: .round))
            for f in frame.mapFeatures where !f.kind.isArea {
                if let p = f.points.first {
                    let a = map(p)
                    let dot = Path(ellipseIn: CGRect(x:a.x-3,y:a.y-3,width:6,height:6))
                    context.fill(dot, with: .color(ViceAtmosphere.coral))
                }
            }
            let projectedRoute = frame.points.map(map)
            var route = Path()
            route.addLines(projectedRoute)
            context.stroke(route, with: .color(NavInk.ink), style: .init(lineWidth: 9, lineCap: .round, lineJoin: .round))
            context.stroke(route, with: .color(NavInk.route), style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round))
            var pointer = Path()
            pointer.move(to: .init(x:rider.x,y:rider.y-11))
            pointer.addLine(to: .init(x:rider.x+8,y:rider.y+7))
            pointer.addLine(to: .init(x:rider.x,y:rider.y+3))
            pointer.addLine(to: .init(x:rider.x-8,y:rider.y+7))
            pointer.closeSubpath()
            context.fill(pointer, with: .color(NavInk.primary))
            context.stroke(pointer, with: .color(NavInk.surface), style: .init(lineWidth: 2, lineJoin: .round))
            drawNames(context, size: size, rider: rider, route: projectedRoute, project: map)
        }
        .accessibilityLabel(frame.streets.isEmpty ? "当前位置及接下来的路线示意" : "当前位置、接下来的路线及周边道路示意")
    }
    private func drawNames(_ context: GraphicsContext, size: CGSize, rider: CGPoint, route: [CGPoint],
                           project: (Vec) -> CGPoint) {
        let viewport = CGRect(x:12,y:55,width:max(0,size.width-24),height:max(0,size.height-66))
        let riderBox = CGRect(x:rider.x-18,y:rider.y-18,width:36,height:36)
        let routeBoxes = zip(route, route.dropFirst()).map { a,b in
            CGRect(x:min(a.x,b.x)-4,y:min(a.y,b.y)-4,width:abs(a.x-b.x)+8,height:abs(a.y-b.y)+8)
        }
        var placed: [CGRect] = []
        for f in frame.mapFeatures where !f.kind.isArea {
            guard placed.count < 2, let name = f.name, !name.isEmpty,
                  name.count <= 22, name.unicodeScalars.allSatisfy({
                      !CharacterSet.controlCharacters.contains($0)
                  }), let anchor = f.points.first else { continue }
            let p = project(anchor)
            guard viewport.contains(p) else { continue }
            let text = context.resolve(Text(verbatim:name)
                .font(.caption2.weight(.semibold)).foregroundStyle(NavInk.primary))
            let measured = text.measure(in: CGSize(width:800,height:80))
            let w = measured.width+12, h = measured.height+6
            guard w.isFinite, h.isFinite, w < viewport.width*0.62 else { continue }
            let proposals = [
                CGRect(x:p.x+8,y:p.y-h/2,width:w,height:h),
                CGRect(x:p.x-w-8,y:p.y-h/2,width:w,height:h),
                CGRect(x:p.x-w/2,y:p.y-h-8,width:w,height:h)
            ]
            let box = proposals.first { box in
                let space = box.insetBy(dx:-2,dy:-2)
                return viewport.contains(space) && !riderBox.intersects(space) &&
                    !routeBoxes.contains(where: { $0.intersects(space) }) &&
                    !placed.contains(where: { $0.intersects(space) })
            }
            guard let box else { continue }
            context.fill(Path(roundedRect:box,cornerRadius:5),with:.color(NavInk.ink.opacity(0.91)))
            context.draw(text, at:CGPoint(x:box.midX,y:box.midY))
            placed.append(box)
        }
    }

}

private struct RouteOverviewCanvas: View {
    let points: [CLLocationCoordinate2D]
    @State private var scale = 1.0
    @State private var offset = CGSize.zero
    @GestureState private var zoom = 1.0
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { box in
            let ratio = min(4, max(1, scale * zoom))
            RouteSketch(points: points)
                .scaleEffect(ratio)
                .offset(clamp(sum(offset, drag), in: box.size, scale: ratio))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(MagnifyGesture()
                    .updating($zoom) { value, state, _ in state = value.magnification }
                    .onEnded { value in
                        scale = min(4, max(1, scale * value.magnification))
                        offset = clamp(offset, in: box.size, scale: scale)
                    })
                .simultaneousGesture(DragGesture()
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in offset = clamp(sum(offset, value.translation), in: box.size, scale: scale) })
                .background(NavInk.surface)
                .clipShape(.rect(cornerRadius: 16))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: scale = min(4, scale + 0.5)
                    case .decrement: scale = max(1, scale - 0.5)
                    @unknown default: break
                    }
                    offset = clamp(offset, in: box.size, scale: scale)
                }
                .accessibilityValue("缩放 \(scale.formatted(.number.precision(.fractionLength(0...1)))) 倍")
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        scale = 1
                        offset = .zero
                    } label: {
                        Label("复位", systemImage: "viewfinder")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(NavInk.primary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(NavInk.panel, in: .rect(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                }
        }
    }

    private func sum(_ a: CGSize, _ b: CGSize) -> CGSize {
        .init(width: a.width + b.width, height: a.height + b.height)
    }

    private func clamp(_ delta: CGSize, in viewport: CGSize, scale: Double) -> CGSize {
        let mx = viewport.width * max(0, scale-1) / 2
        let my = viewport.height * max(0, scale-1) / 2
        return .init(width: min(mx,max(-mx,delta.width)), height:min(my,max(-my,delta.height)))
    }
}
