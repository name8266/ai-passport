import CoreLocation
import Foundation
import Security
import SwiftUI

private enum DriveKey {
    static let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecAttrService as String: "com.vicegrid.passport",
                                  kSecAttrAccount as String: "amap-ios"]
    static func read() -> String? {
        var request = q
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ key: String) -> Bool {
        let data = Data(key.utf8)
        let result = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if result == errSecSuccess { return true }
        guard result == errSecItemNotFound else { return false }
        var request = q
        request[kSecValueData as String] = data
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
    }
    static func remove() { SecItemDelete(q as CFDictionary) }
}

struct CarPlace: Identifiable {
    var id: String { "\(name):\(latitude):\(longitude)" }
    let name: String
    let address: String
    let latitude: Double
    let longitude: Double
}

@MainActor
final class CarDriveModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Phase: Equatable { case idle, waitingGPS, planning, preview, navigating, rerouting }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var places: [CarPlace] = []
    @Published private(set) var selected: CarPlace?
    @Published private(set) var message = "输入城市和目的地"
    @Published private(set) var routePoints: [CLLocationCoordinate2D] = []
    @Published private(set) var remaining = 0
    @Published private(set) var livePresentation: Snapshot?
    private var presentationWatchdog: Timer?
    private var presentationAt: TimeInterval = 0
    private var simulationForeground = true
    private var awaitingSimulationResume = false
    @Published private(set) var consent = UserDefaults.standard.bool(forKey: "drive.amap-privacy.v1")
    @Published private(set) var hasKey = DriveKey.read() != nil
    @Published private(set) var busySearch = false
    @Published private(set) var streetsEnabled = UserDefaults.standard.bool(forKey: "drive.osm-context.v1")
    @Published private(set) var streetStatus = "周边地图未启用"
    @Published private(set) var nearbyMapNames: [String] = []
    @Published private(set) var currentRoad = ""
    @Published private(set) var nextRoad = ""
    private let streetSource = OpenStreetTiles()
    private var streetTask: Task<Void, Never>?
    private var requestedTiles: [StreetTile] = []
    private var streetUpdated = Date.distantPast
    private var alignedContext = StreetVectorTile.Context(areas: [], landmarks: [])
    private var alignedStreets: [StreetVectorTile.Road] = []
    @Published private(set) var simulating = false
    private let sdk = VGCDrivingSDK()
    private let liveActivity = NavigationActivityCoordinator()
    private let permission = CLLocationManager()
    private weak var link: PhoneLink?
    private var matcher: Route?
    private var generation = UUID()
    private var searchGeneration = UUID()
    private var typicalCourse: Double?
    var available: Bool { sdk.available }
    var driving: Bool { phase == .navigating || phase == .rerouting }
    var privacyURL: URL { URL(string: "https://lbs.amap.com/pages/privacy/")! }

    override init() {
        super.init()
        permission.delegate = self
        sdk.onPlaces = { [weak self] list in
            guard let self, self.busySearch else { return }
            self.busySearch = false
            self.places = list.compactMap { dictionary in
                guard let name = dictionary["name"] as? String, !name.isEmpty,
                      let lat = (dictionary["lat"] as? NSNumber)?.doubleValue,
                      let lon = (dictionary["lon"] as? NSNumber)?.doubleValue,
                      CLLocationCoordinate2DIsValid(.init(latitude: lat, longitude: lon)) else { return nil }
                return .init(name: name, address: dictionary["address"] as? String ?? "", latitude: lat, longitude: lon)
            }
            self.message = self.places.isEmpty ? "没有找到匹配地点，试试加上城市名。" : "请选择目的地"
        }
        sdk.onRoute = { [weak self] points, meters in self?.gotRoute(points, meters: meters) }
        sdk.onGuidance = { [weak self] values in self?.gotGuidance(values) }
        sdk.onState = { [weak self] event in self?.sdkState(event) }
    }
    func connectDisplay(_ link: PhoneLink) { self.link = link }
    func setStreetContext(_ enabled: Bool) {
        guard streetsEnabled != enabled else { return }
        streetsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "drive.osm-context.v1")
        streetStatus = enabled ? "路线预览时准备周边地图" : "周边地图未启用"
        if !enabled {
            streetTask?.cancel(); streetTask = nil
            requestedTiles = []; alignedStreets = []
            alignedContext = .init(areas: [], landmarks: []); nearbyMapNames = []
        } else if let origin = routePoints.first, phase == .preview {
            prepareStreets(around: origin)
        }
    }
    private func prepareStreets(around gao: CLLocationCoordinate2D) {
        guard streetsEnabled, streetTask == nil, CLLocationCoordinate2DIsValid(gao) else { return }
        // Tiles are WGS-84, but AMap route and pose share GCJ. Invert the vendor
        // transform only to select a tile; use the same verified forward transform for all geometry.
        var wgs = gao
        for _ in 0..<2 {
            let actual = sdk.alignStreet(wgs)
            wgs.latitude += gao.latitude - actual.latitude
            wgs.longitude += gao.longitude - actual.longitude
        }
        guard CLLocationCoordinate2DIsValid(wgs) else { return }
        let wanted = StreetTile.nearby(wgs, coverageMeters: StreetViewport.tileCoverageMeters)
        if wanted == requestedTiles && (!alignedStreets.isEmpty || Date().timeIntervalSince(streetUpdated) < 18) { return }
        requestedTiles = wanted; streetUpdated = Date()
        streetStatus = "正在加载附近的地图…"
        let source = streetSource
        streetTask = Task { @MainActor [weak self] in
            let map = try? await source.loadMap(wanted)
            guard let self, !Task.isCancelled else { return }
            self.streetTask = nil
            guard self.streetsEnabled, self.requestedTiles == wanted else { return }
            self.alignedStreets = (map?.roads ?? []).map {
                StreetVectorTile.Road(a: self.sdk.alignStreet($0.a), b: self.sdk.alignStreet($0.b))
            }
            self.alignedContext = .init(
                areas: (map?.context.areas ?? []).map { area in
                    .init(kind: area.kind, rings: area.rings.map { $0.map(self.sdk.alignStreet) })
                },
                landmarks: (map?.context.landmarks ?? []).map { place in
                    .init(kind: place.kind, name: place.name, point: self.sdk.alignStreet(place.point))
                })
            self.streetStatus = self.alignedStreets.isEmpty ? "未找到可用周边道路" : "已加载周边参考地图"
            if self.phase == .preview, let selection = self.routePoints.first {
                _ = self.context(around: selection, course: 0)
            }
        }
    }
    private func context(around origin: CLLocationCoordinate2D, course: Double) -> [MapFeature] {
        guard streetsEnabled else { return [] }
        let areas = alignedContext.areas.map { a -> LocalMapContext.Footprint in
            let kind: MapFeatureKind
            switch a.kind {
            case .building: kind = .building
            case .residential: kind = .residential
            case .park: kind = .park
            case .water: kind = .water
            }
            return .init(kind: kind, rings: a.rings.map { $0.map { Route.project($0,from:origin) } })
        }
        let places = alignedContext.landmarks.map { p -> LocalMapContext.Place in
            let kind: MapFeatureKind
            switch p.kind {
            case .settlement: kind = .district
            case .school: kind = .school
            case .civic:
                if p.name.contains("医院") || p.name.contains("卫生院") { kind = .medical }
                else if p.name.contains("车站") || p.name.contains("客运站") { kind = .transit }
                else { kind = .landmark }
            default: kind = .landmark
            }
            return .init(kind: kind, name: p.name, point: Route.project(p.point,from:origin))
        }
        let result = LocalMapContext.select(areas:areas,places:places,course:course)
        let names = result.named.map { "\($0.kind.caption)：\($0.name)" }
        if names != nearbyMapNames { nearbyMapNames = names }
        return result.features
    }
    func allowSDK() {
        UserDefaults.standard.set(true, forKey: "drive.amap-privacy.v1")
        consent = true
    }
    func revokeSDK() {
        stop()
        sdk.disable()
        UserDefaults.standard.set(false, forKey: "drive.amap-privacy.v1")
        consent = false
    }
    func setKey(_ raw: String) -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 16, key.count <= 128, key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else {
            message = "Key 格式不对，请核对是高德 iOS Key。"; return false
        }
        guard DriveKey.save(key) else { message = "不能保存 Key，请解锁 iPhone 后再试。"; return false }
        hasKey = true
        sdk.disable()
        message = "Key 已在本机保存，尚未联网验证。"
        return true
    }
    func removeKey() {
        stop(); sdk.disable(); DriveKey.remove(); hasKey = false
        message = "已移除本机 Key。"
    }
    private func ready() -> Bool {
        guard consent else { message = "须先阅读并同意高德 SDK 隐私说明。"; return false }
        guard let key = DriveKey.read(), sdk.enable(key: key) else {
            message = "高德 SDK 未装载或未设置 iOS Key。"; return false
        }
        return true
    }

    func search(_ query: String) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.count <= 120, !driving, phase != .planning, phase != .waitingGPS, ready() else { return }
        if phase == .preview { stop() }
        places = []; selected = nil; busySearch = true
        message = "正在高德搜索…"
        guard sdk.search(query: term) else { busySearch = false; message = "未能开始地点搜索。"; return }
        let ticket = UUID(); searchGeneration = ticket
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.searchGeneration == ticket, self.busySearch else { return }
            self.busySearch = false
            self.message = "搜索超过 10 秒，请检查网络和 Key。"
        }
    }
    func choose(_ place: CarPlace) {
        guard !driving else { return }
        places = []; selected = place; message = "已选：\(place.name)"
    }
    func resetDestination() {
        stop()
        searchGeneration = UUID()
        busySearch = false
        places = []
        selected = nil
        message = "输入城市和目的地"
    }
    func plan() {
        guard selected != nil, phase == .idle, ready() else { return }
        switch permission.authorizationStatus {
        case .notDetermined:
            phase = .waitingGPS
            message = "请允许定位，以当前位置为起点。"
            permission.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: beginPlan()
        default: message = "请在 iPhone 设置里为 Vice Grid 允许定位。"
        }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in self?.receiveLocationAuthorization(status) }
    }
    private func receiveLocationAuthorization(_ status: CLAuthorizationStatus) {
        guard phase == .waitingGPS else { return }
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: beginPlan()
        case .restricted, .denied: phase = .idle; message = "未获得定位权限，无法自动确定起点。"
        default: break
        }
    }
    private func beginPlan() {
        guard let place = selected else { phase = .idle; return }
        phase = .planning
        message = "高德正在规划汽车路线…"
        let ticket = UUID(); generation = ticket
        guard sdk.plan(latitude: place.latitude, longitude: place.longitude) else {
            phase = .idle; message = "未能发起驾车算路，请确认定位和 Key。"; return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.phase == .planning, self.generation == ticket else { return }
            self.stop()
            self.message = "算路超过 20 秒，请检查网络和定位。"
        }
    }
    private func gotRoute(_ points: [[AnyHashable: Any]], meters: Int) {
        guard phase == .planning || driving else { return }
        let mapped = points.compactMap { data -> CLLocationCoordinate2D? in
            guard let lat = (data["lat"] as? NSNumber)?.doubleValue,
                  let lon = (data["lon"] as? NSNumber)?.doubleValue else { return nil }
            let p = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            return CLLocationCoordinate2DIsValid(p) ? p : nil
        }
        guard meters > 0, let usableRoute = try? Route(mapped, suppliedTurns: []) else {
            if phase == .planning {
                phase = .idle
                routePoints = []; matcher = nil; remaining = 0
                message = "高德未返回可显示的路线，请尝试重新规划。"
            }
            return
        }
        routePoints = mapped
        remaining = meters
        matcher = usableRoute
        if phase == .planning {
            phase = .preview
            if let start = mapped.first { prepareStreets(around: start) }
            message = "汽车路线已规划，请预览后再开始。"
        } else if phase == .rerouting {
            phase = .navigating
            message = "高德已重算路线，等待新指引。"
        }
    }
    func start(simulation: Bool) {
        guard phase == .preview else { return }
        if let accessory = link, !accessory.beginExternalCarDisplay() {
            message = "请先停止另一条路线或设备测试。"; return
        }
        awaitingSimulationResume = false
        phase = .navigating
        simulating = simulation; typicalCourse = nil
        message = simulation ? "高德模拟导航，非实时位置。" : "等待高德的实时驾车指引。"
        if !sdk.begin(simulated: simulation) {
            link?.endExternalCarDisplay()
            phase = .preview; simulating = false; message = "高德未能开始导航。"
        } else {
            armPresentationWatchdog()
            liveActivity.start(simulated: simulation)
        }
    }
    func setForegroundForSimulation(_ enabled: Bool) {
        guard simulationForeground != enabled else { return }
        simulationForeground = enabled
        guard simulating && driving else { return }
        sdk.setEmulatorPaused(!enabled)
        livePresentation = nil
        liveActivity.suspend()
        if enabled {
            presentationAt = ProcessInfo.processInfo.systemUptime
            awaitingSimulationResume = true
            message = "等待新的模拟指引…"
        } else {
            awaitingSimulationResume = false
            message = "模拟已在后台暂停副屏更新。"
            link?.publishExternalCar(nil)
        }
    }
    private func armPresentationWatchdog() {
        presentationWatchdog?.invalidate()
        let timer = Timer(timeInterval:1,repeats:true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.livePresentation != nil || self.awaitingSimulationResume,
                      ProcessInfo.processInfo.systemUptime - self.presentationAt >= 4.5 else { return }
                let wasResuming = self.awaitingSimulationResume
                self.awaitingSimulationResume = false
                self.livePresentation = nil
                self.liveActivity.suspend()
                self.message = self.simulating
                    ? (wasResuming ? "高德还未恢复模拟。可结束后重新开始。" : "等待更新后的模拟位置。")
                    : "等待新的定位，已清除旧指引。"
            }
        }
        presentationWatchdog = timer
        RunLoop.main.add(timer, forMode:.common)
    }
    func stop() {
        generation = UUID()
        presentationWatchdog?.invalidate()
        presentationWatchdog = nil; livePresentation = nil; awaitingSimulationResume = false
        sdk.stop(); link?.endExternalCarDisplay()
        liveActivity.finish()
        phase = .idle; routePoints = []; matcher = nil; simulating = false
        currentRoad = ""; nextRoad = ""; remaining = 0; nearbyMapNames = []
        message = "导航已停止，旧指引已清除。"
    }
    private func sdkState(_ event: String) {
        if event == "rerouting" && driving {
            phase = .rerouting
            message = "偏航：高德正在重算汽车路线。"
            livePresentation = nil
            liveActivity.suspend()
            link?.publishExternalCar(nil)
        } else if event == "rerouteReady" && phase == .rerouting {
            phase = .navigating
            message = "高德已重算路线，等待新指引。"
        } else if event == "waitingSimulatedPosition" && driving && simulating {
            message = "等待高德模拟位置；不会重复发送旧路线。"
        } else if (event == "weakGPS" || event == "staleGPS") && driving && !simulating {
            message = "GPS 弱或已过期，副屏旧指引已清除。"
            livePresentation = nil
            liveActivity.suspend()
            link?.publishExternalCar(nil)
        } else if event == "arrival" || event == "simulationEnd" {
            let label = event == "arrival" ? "已到达目的地。" : "高德模拟导航结束。"
            stop(); message = label
        } else if event.hasPrefix("searchError:") {
            busySearch = false
            message = "高德地点搜索失败（\(event.split(separator: ":").last ?? "")）。请核对 Key。"
        } else if event.hasPrefix("routeError:") || event.hasPrefix("sdkError:") {
            stop()
            message = "高德导航请求失败（\(event.split(separator: ":").last ?? "")）。请核对 Key、网络和账号权限。"
        }
    }
    private func gotGuidance(_ data: [AnyHashable: Any]) {
        guard phase == .navigating, !simulating || simulationForeground else { return }
        func num(_ k: String) -> Double? { (data[k] as? NSNumber)?.doubleValue }
        guard let next = num("next"), (0...10_000_000).contains(next),
              let left = num("remaining"), (0...10_000_000).contains(left),
              let lat = num("lat"), let lon = num("lon"),
              CLLocationCoordinate2DIsValid(.init(latitude: lat, longitude: lon)) else { return }
        remaining = Int(left)
        currentRoad = data["currentRoad"] as? String ?? ""
        nextRoad = data["road"] as? String ?? ""
        let turn = Turn.amap(num("icon").flatMap { (0...255).contains($0) ? Int($0) : nil })
        let speed = num("speed").flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        if let heading = num("heading"), heading >= 0, heading < 360,
           (speed ?? 0) >= 4 || typicalCourse == nil { typicalCourse = heading }
        let gao = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        prepareStreets(around: gao)
        let pose = CLLocation(coordinate: gao, altitude: 0,
                              horizontalAccuracy: 8, verticalAccuracy: -1,
                              course: typicalCourse ?? -1, speed: (speed ?? 0) / 3.6, timestamp: Date())
        // Only a real matched slice is drawable. A short absence is handled by
        // the receiver watchdog, not a dummy line or a misleading turn arrow.
        guard let geometry = matcher?.update(pose), geometry.points.count >= 2 else { return }
        let course = typicalCourse ?? geometry.course
        let streets = streetsEnabled ? StreetViewport.select(alignedStreets.lazy.map {
            Street(a: Route.project($0.a, from: gao), b: Route.project($0.b, from: gao))
        }, course: course) : []
        let step: String
        switch turn {
        case .left: step = "左转"
        case .right: step = "右转"
        case .straight: step = "直行"
        default: step = "前方有复杂指引，请以高德播报为准"
        }
        let prefix = simulating ? "高德模拟：" : "汽车导航："
        message = "\(prefix)\(Int(next)) 米后\(step)"
        let total = matcher?.total ?? Double(max(1, remaining))
        let frame = Snapshot(points:geometry.points,turn:turn,next:next,remaining:left,
                             course:course,speed:speed,
                             progress:min(100,max(0,(1-left/total)*100)),streets:streets,
                             mapFeatures:context(around:gao,course:course))
        presentationAt = ProcessInfo.processInfo.systemUptime
        awaitingSimulationResume = false
        livePresentation = frame
        liveActivity.update(snapshot:frame)
        link?.publishExternalCar(frame)
    }
}
