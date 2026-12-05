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

final class CarDriveModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Phase: Equatable { case idle, waitingGPS, planning, preview, navigating, rerouting }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var places: [CarPlace] = []
    @Published private(set) var selected: CarPlace?
    @Published private(set) var message = "输入城市和目的地"
    @Published private(set) var routePoints: [CLLocationCoordinate2D] = []
    @Published private(set) var remaining = 0
    @Published private(set) var consent = UserDefaults.standard.bool(forKey: "drive.amap-privacy.v1")
    @Published private(set) var hasKey = DriveKey.read() != nil
    @Published private(set) var busySearch = false
    @Published private(set) var streetsEnabled = UserDefaults.standard.bool(forKey: "drive.osm-context.v1")
    @Published private(set) var streetStatus = "路网未启用"
    @Published private(set) var currentRoad = ""
    @Published private(set) var nextRoad = ""
    private let streetSource = OpenStreetTiles()
    private var streetTask: Task<Void, Never>?
    private var requestedTiles: [StreetTile] = []
    private var streetUpdated = Date.distantPast
    private var alignedStreets: [StreetVectorTile.Road] = []
    @Published private(set) var simulating = false
    private let sdk = VGCDrivingSDK()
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
        streetStatus = enabled ? "路线预览时准备周边路网" : "路网未启用"
        if !enabled {
            streetTask?.cancel(); streetTask = nil
            requestedTiles = []; alignedStreets = []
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
        let wanted = StreetTile.nearby(wgs)
        if wanted == requestedTiles && (!alignedStreets.isEmpty || Date().timeIntervalSince(streetUpdated) < 18) { return }
        requestedTiles = wanted; streetUpdated = Date()
        streetStatus = "准备附近真实道路…"
        let source = streetSource
        streetTask = Task { @MainActor [weak self] in
            let roads = try? await source.load(wanted)
            guard let self, !Task.isCancelled else { return }
            self.streetTask = nil
            guard self.streetsEnabled, self.requestedTiles == wanted else { return }
            self.alignedStreets = (roads ?? []).map {
                StreetVectorTile.Road(a: self.sdk.alignStreet($0.a), b: self.sdk.alignStreet($0.b))
            }
            self.streetStatus = self.alignedStreets.isEmpty ? "没有可用路网，暂时只显示路线" : "附近真实道路已加载"
        }
    }
    private func visibleRoads(around origin: CLLocationCoordinate2D) -> [Street] {
        guard streetsEnabled else { return [] }
        let rad = (typicalCourse ?? 0) * .pi / 180
        let look = Vec(x: sin(rad) * 45, y: -cos(rad) * 45)
        var candidates: [(Double, Street)] = []
        var seen: Set<String> = []
        for edge in alignedStreets {
            let a = Route.project(edge.a, from: origin), b = Route.project(edge.b, from: origin)
            let d = b - a, l = d.length
            guard l >= 7, a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite,
                  max(abs(a.x),abs(a.y),abs(b.x),abs(b.y)) <= 1200 else { continue }
            let t = min(1,max(0,(look-a).dot(d)/d.dot(d)))
            let gap = (a + d*t - look).length
            if gap > 175 { continue }
            let first = "\(Int(a.x/4)),\(Int(a.y/4))", last = "\(Int(b.x/4)),\(Int(b.y/4))"
            let token = first < last ? first+":"+last : last+":"+first
            if seen.insert(token).inserted { candidates.append((gap-min(l,130)*0.23, .init(a:a,b:b))) }
        }
        return candidates.sorted { $0.0 < $1.0 }.prefix(12).map { $0.1 }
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
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard phase == .waitingGPS else { return }
        switch manager.authorizationStatus {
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
        routePoints = mapped
        remaining = max(0, meters)
        matcher = try? Route(mapped, suppliedTurns: [])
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
        guard phase == .preview, let link, link.beginExternalCarDisplay() else {
            message = "请先停止其他正在运行的测试。"; return
        }
        simulating = simulation; typicalCourse = nil
        phase = .navigating
        message = simulation ? "高德模拟导航，非实时位置。" : "等待高德的实时驾车指引。"
        if !sdk.begin(simulated: simulation) {
            link.endExternalCarDisplay()
            phase = .preview; simulating = false; message = "高德未能开始导航。"
        }
    }
    func stop() {
        generation = UUID()
        sdk.stop(); link?.endExternalCarDisplay()
        phase = .idle; routePoints = []; matcher = nil; simulating = false
        currentRoad = ""; nextRoad = ""; remaining = 0
        message = "导航已停止，旧指引已清除。"
    }
    private func sdkState(_ event: String) {
        if event == "rerouting" && driving {
            phase = .rerouting
            message = "偏航：高德正在重算汽车路线。"
            link?.publishExternalCar(nil)
        } else if event == "rerouteReady" && phase == .rerouting {
            phase = .navigating
            message = "高德已重算路线，等待新指引。"
        } else if (event == "weakGPS" || event == "staleGPS") && driving {
            message = "GPS 弱或已过期，副屏旧指引已清除。"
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
        guard phase == .navigating else { return }
        func num(_ k: String) -> Double? { (data[k] as? NSNumber)?.doubleValue }
        guard let next = num("next"), next >= 0, let left = num("remaining"), left >= 0,
              let k = num("icon") else { link?.publishExternalCar(nil); return }
        remaining = Int(left)
        currentRoad = data["currentRoad"] as? String ?? ""
        nextRoad = data["road"] as? String ?? ""
        let turn: Turn
        switch Int(k) {
        case 2, 4: turn = .left
        case 3, 5: turn = .right
        case 9, 20: turn = .straight
        default:
            message = "高德提示：\(Int(next)) 米后有复杂路口，请看手机确认。"
            link?.publishExternalCar(nil)
            return
        }
        let speed = num("speed")
        if let heading = num("heading"), heading >= 0, heading < 360,
           (speed ?? 0) >= 4 || typicalCourse == nil { typicalCourse = heading }
        var relative: [Vec] = [.init(x: 0, y: 0), .init(x: 0, y: 0)]
        var streets: [Street] = []
        if let lat = num("lat"), let lon = num("lon") {
            let gao = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            prepareStreets(around: gao)
            streets = visibleRoads(around: gao)
            let pose = CLLocation(coordinate: gao, altitude: 0,
                                  horizontalAccuracy: 8, verticalAccuracy: -1,
                                  course: typicalCourse ?? 0, speed: (speed ?? 0) / 3.6, timestamp: Date())
            if let geometry = matcher?.update(pose), geometry.points.count >= 2 { relative = geometry.points }
        }
        let step = turn == .left ? "左转" : turn == .right ? "右转" : "直行"
        let prefix = simulating ? "高德模拟：" : "汽车导航："
        message = "\(prefix)\(Int(next)) 米后\(step)"
        let total = matcher?.total ?? Double(max(1, remaining))
        link?.publishExternalCar(.init(points: relative, turn: turn, next: next, remaining: left,
                                      course: typicalCourse ?? 0, speed: speed,
                                      progress: min(100, max(0, (1 - left / total) * 100)), streets: streets))
    }
}
