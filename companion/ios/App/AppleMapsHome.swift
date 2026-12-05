import CoreLocation
import MapKit
import SwiftUI

/// Apple MapKit can preview routes, but does not provide this app with
/// live turn-by-turn guidance. The native Maps app owns that session.
struct AppleMapsHome: View {
    let openSettings: () -> Void
    var openDevice: (() -> Void)? = nil

    @StateObject private var places = AppleMapsPlanner()
    @State private var camera: MapCameraPosition = .automatic
    @State private var term = ""
    @FocusState private var editing: Bool

    private var searchTerms: String { term.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                masthead
                if !editing, places.selected != nil {
                    previewMap
                } else if !editing && places.hits.isEmpty && !places.busySearch {
                    intro
                }
                if let selected = places.selected {
                    selection(selected)
                } else {
                    query
                    results
                }
                if let notice = places.notice {
                    Label(notice, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(AppleMapInk.secondary)
                        .accessibilityLabel(notice)
                }
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .background(AppleMapInk.background.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: places.cameraTarget) { _, _ in adjustCamera() }
    }

    private var masthead: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("VICE GRID")
                    .font(.system(.subheadline,design:.serif).weight(.black).italic())
                    .tracking(1.5)
                    .foregroundStyle(ViceAtmosphere.route)
                    .accessibilityHidden(true)
                Text("导航")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(AppleMapInk.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            Button(action: openSettings) {
                Label("Apple 地图", systemImage: "map")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppleMapInk.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(AppleMapInk.panel, in: Capsule())
                    .overlay { Capsule().strokeBorder(AppleMapInk.rule).allowsHitTesting(false) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("当前使用 Apple 地图")
            .accessibilityHint("前往设置切换地图来源")
        }
    }

    private var intro: some View {
        ZStack(alignment:.bottomLeading) {
            ViceCoastArtwork()
            LinearGradient(colors:[.clear,ViceAtmosphere.shadow.opacity(0.9)],
                           startPoint:.center,endPoint:.bottom)
            VStack(alignment:.leading,spacing:4) {
                Text("准备出发")
                    .font(.title3.weight(.bold)).foregroundStyle(ViceAtmosphere.text)
                    .accessibilityAddTraits(.isHeader)
                Text("免 Key  ·  Passport 可选")
                    .font(.caption.weight(.semibold)).foregroundStyle(ViceAtmosphere.mint)
            }
            .padding(15)
        }
        .frame(height:190)
        .clipShape(.rect(cornerRadius:18))
        .overlay { RoundedRectangle(cornerRadius:18).strokeBorder(AppleMapInk.rule).allowsHitTesting(false) }
    }

    private var query: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("要去哪里？")
                .font(.title2.weight(.bold))
                .foregroundStyle(AppleMapInk.primary)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.headline)
                    .foregroundStyle(AppleMapInk.secondary)
                    .accessibilityHidden(true)
                TextField("城市、地名或地址", text: $term)
                    .foregroundStyle(AppleMapInk.primary)
                    .focused($editing)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit(search)
                    .accessibilityLabel("搜索目的地")
                if !term.isEmpty {
                    Button {
                        term = ""
                        places.reset()
                        editing = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppleMapInk.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索内容")
                }
                Button(action: search) {
                    Text("搜索")
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 13)
                        .frame(minHeight: 44)
                        .foregroundStyle(AppleMapInk.background)
                        .background(searchTerms.isEmpty ? AppleMapInk.secondary : AppleMapInk.accent,
                                    in: .rect(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .disabled(searchTerms.isEmpty)
            }
            .padding(.leading, 13)
            .padding([.trailing, .vertical], 5)
            .background(AppleMapInk.panel, in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(editing ? AppleMapInk.accent : AppleMapInk.rule)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var results: some View {
        if places.busySearch {
            HStack(spacing: 9) {
                ProgressView().tint(AppleMapInk.accent)
                Text("正在搜索 Apple 地图…")
                    .font(.footnote)
                    .foregroundStyle(AppleMapInk.secondary)
            }
        } else if !places.hits.isEmpty {
            card {
                Text("搜索结果")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppleMapInk.secondary)
                ForEach(places.hits) { hit in
                    Button {
                        editing = false
                        places.select(hit)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mappin")
                                .foregroundStyle(AppleMapInk.accent)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(AppleMapInk.primary)
                                if !hit.address.isEmpty {
                                    Text(hit.address)
                                        .font(.caption)
                                        .foregroundStyle(AppleMapInk.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(AppleMapInk.secondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 7)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("设为目的地")
                    if hit.id != places.hits.last?.id { Divider().overlay(AppleMapInk.rule) }
                }
            }
        } else if places.notice == nil {
            Text("加上城市名，更容易找到同名地点。")
                .font(.footnote)
                .foregroundStyle(AppleMapInk.secondary)
        }
    }

    private var previewMap: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            if let route = places.route {
                MapPolyline(route.polyline)
                    .stroke(AppleMapInk.route, style: .init(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if let place = places.selected {
                Marker(place.name, coordinate: place.coordinate)
                    .tint(AppleMapInk.accent)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .frame(height: 238)
        .clipShape(.rect(cornerRadius: 18))
        .accessibilityLabel(places.route != nil ? "Apple 地图驾车路线预览" : "Apple 地图目的地位置")
    }

    private func selection(_ place: AppleMapsPlanner.Hit) -> some View {
        card {
            Text(place.name)
                .font(.title2.weight(.bold))
                .foregroundStyle(AppleMapInk.primary)
                .accessibilityAddTraits(.isHeader)
            if !place.address.isEmpty {
                Text(place.address)
                    .font(.subheadline)
                    .foregroundStyle(AppleMapInk.secondary)
            }
            if let route = places.route {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { routeDistance(route); Spacer(minLength: 6); routeTime(route) }
                    VStack(alignment: .leading, spacing: 6) { routeDistance(route); routeTime(route) }
                }
            }
            action("打开 Apple 地图导航", systemImage: "location.north.fill", filled: true) {
                places.openInMaps()
            }
            if places.busyRoute {
                HStack(spacing: 9) {
                    ProgressView().tint(AppleMapInk.accent)
                    Text("正在预览路线…")
                        .font(.footnote)
                        .foregroundStyle(AppleMapInk.secondary)
                }
                action("取消预览", systemImage: "xmark") { places.cancelRoute() }
            } else {
                action(places.route == nil ? "预览驾车路线" : "重新预览路线", systemImage: "map") {
                    places.preview()
                }
            }
            action("更换目的地", systemImage: "magnifyingglass") {
                places.reset()
                term = ""
                editing = true
            }
            Text("在 Apple 地图确认并点「出发」后才开始语音导航，不会同步到 Passport 或此 App 的灵动岛。")
                .font(.caption)
                .foregroundStyle(AppleMapInk.secondary)
            if let openDevice {
                Button(action: openDevice) {
                    Text("查看设备").font(.footnote.weight(.semibold)).foregroundStyle(AppleMapInk.accent)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func routeDistance(_ route: MKRoute) -> some View {
        let meters = max(0, route.distance)
        let description = meters < 1000 ? "\(Int(meters.rounded())) 米" :
            "\((meters / 1000).formatted(.number.precision(.fractionLength(0...1)))) 公里"
        return Label(description, systemImage: "car.side")
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(AppleMapInk.primary)
            .accessibilityLabel("路程约 \(description)")
    }

    private func routeTime(_ route: MKRoute) -> some View {
        let total = max(1, Int((route.expectedTravelTime / 60).rounded()))
        let duration = total >= 60 ? "\(total / 60) 小时 \(total % 60) 分钟" : "\(total) 分钟"
        return Label("约 \(duration)", systemImage: "clock")
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(AppleMapInk.secondary)
    }

    private func search() {
        guard !searchTerms.isEmpty else { return }
        editing = false
        places.search(searchTerms)
    }

    private func adjustCamera() {
        if let rect = places.route?.polyline.boundingMapRect, !rect.isNull, !rect.isEmpty {
            let pad = max(500, max(rect.size.width, rect.size.height) * 0.23)
            camera = .rect(rect.insetBy(dx: -pad, dy: -pad))
        } else if let point = places.selected?.coordinate {
            camera = .region(.init(center: point, latitudinalMeters: 850, longitudinalMeters: 850))
        } else {
            camera = .automatic
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppleMapInk.panel, in: .rect(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(AppleMapInk.rule).allowsHitTesting(false) }
    }

    private func action(_ title: String, systemImage: String, filled: Bool = false,
                        _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(filled ? AppleMapInk.background : AppleMapInk.primary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: filled ? 49 : 44)
                .padding(.horizontal, 9)
                .background(filled ? ViceAtmosphere.primaryAction : AppleMapInk.background, in: .rect(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(filled ? Color.clear : AppleMapInk.rule)
                        .allowsHitTesting(false)
                }
        }
        .buttonStyle(.plain)
    }
}

@MainActor
private final class AppleMapsPlanner: ObservableObject {
    struct Hit: Identifiable {
        let id = UUID()
        let item: MKMapItem
        let name: String
        let address: String
        let coordinate: CLLocationCoordinate2D
    }

    @Published private(set) var hits: [Hit] = []
    @Published private(set) var selected: Hit?
    @Published private(set) var route: MKRoute?
    @Published private(set) var busySearch = false
    @Published private(set) var busyRoute = false
    @Published private(set) var notice: String?
    @Published private(set) var cameraTarget = UUID()

    private var generation = UUID()
    private var activeSearch: MKLocalSearch?
    private var activeDirections: MKDirections?

    func search(_ typedQuery: String) {
        let keywords = typedQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keywords.isEmpty else { return }
        reset()
        guard keywords.count <= 120 else {
            notice = "请把地点名称或地址缩短到 120 字以内。"
            return
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = keywords
        request.resultTypes = [.address, .pointOfInterest]
        let operation = MKLocalSearch(request: request)
        activeSearch = operation
        busySearch = true
        let generation = self.generation
        operation.start { [weak self] response, error in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.activeSearch = nil
                self.busySearch = false
                let found = response?.mapItems ?? []
                self.hits = self.filtered(found)
                if self.hits.isEmpty {
                    self.notice = error == nil
                        ? "没有找到地点。试试加上城市、区县或更完整的名称。"
                        : "Apple 地图暂时不能搜索。请检查网络，或更换关键词重试。"
                }
            }
        }
    }

    func select(_ hit: Hit) {
        reset()
        selected = hit
        cameraTarget = UUID()
    }

    func preview() {
        guard let selected else { return }
        cancelRoute()
        notice = nil
        route = nil
        cameraTarget = UUID()
        let request = MKDirections.Request()
        request.source = .forCurrentLocation()
        request.destination = selected.item
        request.transportType = .automobile
        request.requestsAlternateRoutes = false
        let operation = MKDirections(request: request)
        activeDirections = operation
        busyRoute = true
        let generation = self.generation
        operation.calculate { [weak self] response, error in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.activeDirections = nil
                self.busyRoute = false
                self.route = response?.routes.first(where: {
                    $0.polyline.pointCount >= 2 && $0.distance.isFinite && $0.distance > 0 && $0.distance <= 50_000_000 &&
                        $0.expectedTravelTime.isFinite && $0.expectedTravelTime > 0 && $0.expectedTravelTime <= 31_536_000
                })
                self.cameraTarget = UUID()
                if self.route == nil {
                    self.notice = error == nil
                        ? "没有返回可预览的汽车路线。可以直接打开 Apple 地图。"
                        : "无法预览路线。请检查网络或定位，也可直接打开 Apple 地图。"
                }
            }
        }
    }

    func openInMaps() {
        guard let selected else { return }
        if !selected.item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]) {
            notice = "没能打开 Apple 地图。请确认手机已安装“地图”应用，再试一次。"
        }
    }

    func cancelRoute() {
        generation = UUID()
        activeDirections?.cancel()
        activeDirections = nil
        busyRoute = false
    }

    func reset() {
        cancelRoute()
        activeSearch?.cancel()
        activeSearch = nil
        busySearch = false
        selected = nil
        hits = []
        route = nil
        notice = nil
        cameraTarget = UUID()
    }

    private func filtered(_ items: [MKMapItem]) -> [Hit] {
        var shown: [Hit] = []
        for item in items {
            guard !item.isCurrentLocation else { continue }
            let coordinate: CLLocationCoordinate2D
            let addressText: String?
            if #available(iOS 26.0, macOS 26.0, *) {
                coordinate = item.location.coordinate
                addressText = item.address?.shortAddress ?? item.address?.fullAddress ??
                    item.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true)
            } else {
                coordinate = item.placemark.coordinate
                addressText = item.placemark.title
            }
            guard CLLocationCoordinate2DIsValid(coordinate) else { continue }
            let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { continue }
            let address = addressText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !shown.contains(where: {
                $0.name == name && abs($0.coordinate.latitude - coordinate.latitude) < 0.00002 &&
                abs($0.coordinate.longitude - coordinate.longitude) < 0.00002
            }) else { continue }
            shown.append(.init(item: item, name: name, address: address == name ? "" : address, coordinate: coordinate))
            if shown.count == 8 { break }
        }
        return shown
    }
}

private enum AppleMapInk {
    static let background = ViceAtmosphere.ink
    static let panel = ViceAtmosphere.panel
    static let rule = ViceAtmosphere.line
    static let primary = ViceAtmosphere.text
    static let secondary = ViceAtmosphere.mutedText
    static let accent = ViceAtmosphere.mint
    static let route = ViceAtmosphere.route
}
