import CoreBluetooth
import CoreLocation
import SwiftUI
import MapKit
import UniformTypeIdentifiers

final class PhoneLink: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate, CLLocationManagerDelegate {
    @Published private(set) var gps = "请选择目的地"
    @Published private(set) var overviewRevision = UUID()
    @Published private(set) var onlinePreviewReady = false
    @Published private(set) var onlinePreviewMeters: Double?
    private var planningPreview = false
    private var activeDestination: RideDestination?
    private var deviation = RideDeviationGate()
    private var onlineTask: Task<Void, Never>?
    private var routeGeneration = UUID()
    private lazy var planner: RidePlanner? = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "ViceGridPrivateMotorcycleRouteURL") as? String,
              let endpoint = URL(string: value), let provider = ValhallaMotorcycleRouter(endpoint: endpoint) else { return nil }
        return RidePlanner(provider: provider)
    }()
    var hasOnlineRouter: Bool { planner != nil }
    var hasSelectedOnlineDestination: Bool { activeDestination != nil }
    @Published private(set) var bluetooth = "Bluetooth starting"
    @Published private(set) var routing = false
    @Published private(set) var hasRoute = false
    @Published private(set) var ready = false
    @Published private(set) var demoRunning = false
    @Published private(set) var externalCarActive = false
    @Published private(set) var demoStatus = "仅发送模拟路线，不读取 GPS。"
    private var demoAcknowledgedWrites = 0
    @Published private(set) var routeName = ""
    @Published private(set) var overview: [CLLocationCoordinate2D] = []
    @Published private(set) var mapPosition: MapCameraPosition = .automatic
    @Published private(set) var streetStatus = "No optional road file"
    private var radio: CBCentralManager!
    private var phoneGPS = CLLocationManager()
    private var device: CBPeripheral?
    private var inbox: CBCharacteristic?
    private var route: Route?
    private var seq: UInt8 = 0
    private var pending: [Data] = []
    private var latest: (Date, Snapshot?)?
    private var busy = false
    private enum BluetoothPhase: String { case idle, scanning, connecting, discovering, pairing, ready }
    private var explicitRestart = false
    private func errorSuffix(_ error: Error?) -> String {
        guard let e = error as NSError? else { return "" }
        return " (\(e.domain) \(e.code))"
    }
    private var bluetoothPhase: BluetoothPhase = .idle
    private var bluetoothToken = UUID()
    private var askedToLink = false
    private let service = CBUUID(string: Wire.service)
    private let write = CBUUID(string: Wire.write)

    override init() {
        super.init()
        radio = CBCentralManager(delegate: self, queue: .main,
                                 options: [CBCentralManagerOptionRestoreIdentifierKey: "vice-grid-central"])
        phoneGPS.delegate = self
        phoneGPS.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        phoneGPS.distanceFilter = kCLDistanceFilterNone
        phoneGPS.activityType = .automotiveNavigation
        phoneGPS.pausesLocationUpdatesAutomatically = false
    }
    func load(_ url: URL) {
        do {
            if routing { stop() }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 5_000_000 else { throw RouteError.tooLarge }
            let points = try GPX.read(Data(contentsOf: url, options: .mappedIfSafe))
            route = try Route(points)
            overview = points
            mapPosition = .automatic
            routeName = url.deletingPathExtension().lastPathComponent
            overviewRevision = UUID()
            streetStatus = "No optional road file"
            hasRoute = true
            gps = "Route ready"
        } catch { gps = error.localizedDescription }
    }
    func loadRoads(_ url: URL) {
        guard let origin = route?.origin else { return }
        do {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 8_000_000 else { throw RouteError.tooLarge }
            route?.roads = try RoadLayer(data: Data(contentsOf: url, options: .mappedIfSafe), origin: origin)
            streetStatus = "Road context loaded (local file)"
        } catch { streetStatus = "Could not open road GeoJSON" }
    }
    func planOnline(_ destination: RideDestination) {
        guard !routing, !demoRunning, planner != nil else { return }
        route = nil; overview = []; hasRoute = false
        onlinePreviewReady = false; onlinePreviewMeters = nil
        planningPreview = true
        activeDestination = destination
        deviation = RideDeviationGate()
        routeName = destination.name
        startRequest()
    }
    func startPlannedNavigation() {
        guard activeDestination != nil, onlinePreviewReady, hasRoute, !routing, !demoRunning else { return }
        onlinePreviewReady = false
        planningPreview = false
        deviation = RideDeviationGate()
        startRequest()
    }
    func start() {
        guard !externalCarActive else { return }
        guard (hasRoute || activeDestination != nil), !routing, !demoRunning else { return }
        switch phoneGPS.authorizationStatus {
        case .notDetermined: phoneGPS.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: beginGPS()
        default: gps = "Allow location in iPhone Settings."
        }
    }
    private func beginGPS() {
        routing = true; gps = "Waiting for GPS"
        phoneGPS.allowsBackgroundLocationUpdates = !planningPreview
        phoneGPS.showsBackgroundLocationIndicator = !planningPreview
        phoneGPS.startUpdatingLocation()
    }
    func stop() {
        routing = false
        onlineTask?.cancel()
        onlineTask = nil
        routeGeneration = UUID()
        planningPreview = false; onlinePreviewReady = false; onlinePreviewMeters = nil
        if activeDestination != nil { route = nil; overview = []; hasRoute = false }
        activeDestination = nil
        phoneGPS.stopUpdatingLocation()
        phoneGPS.allowsBackgroundLocationUpdates = false
        gps = "Route stopped"
        send(nil)
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if (hasRoute || activeDestination != nil) && !routing && gps == "Waiting for location permission" &&
            (manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways) {
            beginGPS()
        }
    }
    func startRequest() {
        if phoneGPS.authorizationStatus == .notDetermined { gps = "Waiting for location permission" }
        start()
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard routing, let sample = locations.last else { return }
        guard let destination = activeDestination else {
            let next = route?.update(sample)
            gps = next.map { "Next maneuver: \(Int($0.next.rounded())) m" } ?? "GPS weak or off route"
            send(next)
            return
        }
        let now = Date()
        let fix = RideFix(coordinate: .init(lat: sample.coordinate.latitude, lon: sample.coordinate.longitude),
                          horizontalAccuracy: sample.horizontalAccuracy, at: sample.timestamp)
        guard fix.isFresh(at: now) else {
            _ = deviation.observe(fix, match: .unknown, now: now)
            if onlineTask == nil { gps = "定位精度不足，已暂停转向提示。" }
            send(nil); return
        }
        guard onlineTask == nil else { return }
        guard route != nil else {
            calculateOnline(destination, fix: fix, now: now, isReroute: false)
            return
        }
        let next = route?.update(sample)
        let action = deviation.observe(fix, match: next == nil ? .offRoute : .onRoute, now: now)
        switch action {
        case .keepGuidance:
            gps = "下一步还有 \(Int((next?.next ?? 0).rounded())) 米"
            send(next)
        case .clearGuidance:
            gps = "尚未匹配到路线，已暂停提示。"
            send(nil)
        case .requestReroute:
            calculateOnline(destination, fix: fix, now: now, isReroute: true)
        }
    }
    private func calculateOnline(_ destination: RideDestination, fix: RideFix, now: Date, isReroute: Bool) {
        guard onlineTask == nil, let planner else { return }
        let generation = routeGeneration
        gps = isReroute ? "已偏航，正在重新规划摩托路线…" : "正在规划摩托路线…"
        send(nil)
        onlineTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.routeGeneration == generation { self.onlineTask = nil } }
            do {
                let answer = try await planner.route(to: destination, from: fix, now: now)
                guard self.routeGeneration == generation, self.routing, !Task.isCancelled else { return }
                let coordinates = answer.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                self.route = try Route(coordinates, suppliedTurns: answer.cues)
                self.overview = coordinates
                self.overviewRevision = UUID()
                self.hasRoute = true
                if self.planningPreview {
                    self.planningPreview = false
                    self.routing = false
                    self.onlinePreviewReady = true
                    self.onlinePreviewMeters = answer.distanceMeters
                    self.phoneGPS.stopUpdatingLocation()
                    self.phoneGPS.allowsBackgroundLocationUpdates = false
                    self.gps = "路线已规划，请看一眼再开始。"
                } else {
                    self.gps = "路线已更新，等待最新定位。"
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.routeGeneration == generation else { return }
                self.stop()
                self.gps = "算路失败：\(error.localizedDescription)"
            }
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        gps = "GPS unavailable"
        send(nil)
    }
    // This bench sends a synthetic right turn through the normal BLE path.
    // Silence exercises the Passport's own watchdog, rather than faking a clear.
    func runScreenDemo() {
        guard ready, !routing, !demoRunning, !externalCarActive else { return }
        demoRunning = true
        demoAcknowledgedWrites = 0
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.demoRunning = false }
            for distance in [160.0, 120.0, 80.0] {
                guard self.ready else { self.demoStatus = "演示中断：蓝牙已断开。"; return }
                self.demoStatus = "模拟右转：\(Int(distance)) 米"
                self.send(self.demoFrame(distance: distance))
                try? await Task.sleep(nanoseconds: 1_600_000_000)
            }
            guard self.ready else { self.demoStatus = "演示中断：蓝牙已断开。"; return }
            self.demoStatus = "暂停 6 秒：请看 Passport 是否清掉旧箭头。"
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard self.ready else { self.demoStatus = "演示中断：蓝牙已断开。"; return }
            self.demoStatus = "恢复信号：请看是否重新显示右转 55 米。"
            self.send(self.demoFrame(distance: 55))
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard self.ready else { self.demoStatus = "演示中断：蓝牙已断开。"; return }
            self.send(nil)
            try? await Task.sleep(nanoseconds: 700_000_000)
            self.demoStatus = self.ready
                ? "演示结束；\(self.demoAcknowledgedWrites) 次蓝牙写入获确认。另请确认实体屏的变化。"
                : "演示结束前蓝牙断开。"
        }
    }
    private func demoFrame(distance: Double) -> Snapshot {
        let corner = -distance
        return .init(points: [.init(x: 0, y: 0), .init(x: 0, y: corner),
                              .init(x: 90, y: corner), .init(x: 90, y: corner - 58)],
                     turn: .right, next: distance, remaining: distance + 148, course: 0,
                     speed: 36, progress: (180 - distance) / 2,
                     streets: [
                        .init(a: .init(x: -115, y: -45), b: .init(x: 114, y: -45)),
                        .init(a: .init(x: -115, y: corner), b: .init(x: 114, y: corner)),
                        .init(a: .init(x: 0, y: -210), b: .init(x: 0, y: 130)),
                        .init(a: .init(x: 75, y: -210), b: .init(x: 75, y: 130))
                     ])
    }
    private func setBluetooth(_ phase: BluetoothPhase, text: String,
                              timeout: TimeInterval? = nil, timeoutText: String = "") {
        let token = UUID()
        bluetoothToken = token
        bluetoothPhase = phase
        bluetooth = text
        ready = phase == .ready
        guard let timeout else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, self.bluetoothToken == token else { return }
            self.endBluetoothAttempt(timeoutText)
        }
    }
    private func endBluetoothAttempt(_ message: String) {
        askedToLink = false
        explicitRestart = false
        radio.stopScan()
        setBluetooth(.idle, text: message)
        if let device { radio.cancelPeripheralConnection(device) }
    }
    func connect() {
        guard bluetoothPhase != .ready else { return }
        guard radio.state == .poweredOn else {
            centralManagerDidUpdateState(radio)
            return
        }
        askedToLink = true
        if let device, device.state != .disconnected {
            guard !explicitRestart else { return }
            explicitRestart = true
            setBluetooth(.idle, text: "Restarting Bluetooth…", timeout: 5,
                         timeoutText: "Could not restart. Close Vice Grid and reopen it.")
            radio.cancelPeripheralConnection(device)
            return
        }
        clearLink()
        scan()
    }
    private func scan() {
        guard askedToLink, device == nil, radio.state == .poweredOn else { return }
        radio.stopScan()
        setBluetooth(.scanning, text: "Looking for ViceGrid", timeout: 12,
                     timeoutText: "No Passport found. Move closer and tap Connect again.")
        radio.scanForPeripherals(withServices: [service])
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if device == nil, askedToLink { scan() }
            else if device == nil { setBluetooth(.idle, text: "Ready to connect") }
        case .unauthorized:
            askedToLink = false
            clearLink()
            setBluetooth(.idle, text: "Allow Bluetooth for Vice Grid in iPhone Settings.")
        case .poweredOff:
            askedToLink = false
            clearLink()
            setBluetooth(.idle, text: "Turn on Bluetooth on iPhone.")
        default:
            clearLink()
            setBluetooth(.idle, text: "Bluetooth unavailable")
        }
    }
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first,
              p.state == .connected || p.state == .connecting else { return }
        device = p; p.delegate = self; askedToLink = true
        if p.state == .connected { discover(p) }
        else { showConnecting() }
    }
    private func showConnecting() {
        setBluetooth(.connecting, text: "Passport found. Connecting…", timeout: 12,
                     timeoutText: "Passport found, but the Bluetooth connection timed out. Tap Connect to retry.")
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard askedToLink, bluetoothPhase == .scanning, device == nil else { return }
        device = p; p.delegate = self
        radio.stopScan()
        showConnecting()
        if p.state == .connected { discover(p) }
        else { radio.connect(p) }
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard device === p else { return }
        // CoreBluetooth can deliver a late/duplicate success after restoration
        // already advanced this peripheral to discovery or secure GATT.
        // An out-of-order callback is not permission to cancel the active link.
        guard askedToLink, !explicitRestart, bluetoothPhase == .connecting else { return }
        discover(p)
    }
    private func discover(_ p: CBPeripheral) {
        p.delegate = self
        setBluetooth(.discovering, text: "Checking the navigation service…", timeout: 8,
                     timeoutText: "Connected, but the navigation service did not respond. Tap Connect to retry.")
        p.discoverServices([service])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard device === p else { return }
        let restarting = askedToLink && explicitRestart
        explicitRestart = false
        clearLink()
        if restarting { scan() }
        else if askedToLink {
            endBluetoothAttempt("Bluetooth could not connect" + errorSuffix(error) + ". Tap Connect to retry.")
        }
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard device === p else { return }
        let phase = bluetoothPhase
        let restart = askedToLink && (explicitRestart || phase == .ready)
        explicitRestart = false
        clearLink()
        if restart { scan() }
        else if askedToLink {
            endBluetoothAttempt("Bluetooth disconnected during \(phase.rawValue)" + errorSuffix(error) + ". Tap Connect to retry.")
        }
    }
    private func clearLink() {
        device = nil; inbox = nil; ready = false; pending = []; busy = false
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard device === p, bluetoothPhase == .discovering else { return }
        guard error == nil, let found = p.services?.first(where: { $0.uuid == service }) else {
            endBluetoothAttempt("Passport navigation service unavailable" + errorSuffix(error) + ". Tap Connect to retry."); return
        }
        p.discoverCharacteristics([write], for: found)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor svc: CBService, error: Error?) {
        guard device === p, bluetoothPhase == .discovering else { return }
        guard error == nil, let c = svc.characteristics?.first(where: { $0.uuid == write && $0.properties.contains(.write) }) else {
            endBluetoothAttempt("Passport route channel unavailable" + errorSuffix(error) + ". Tap Connect to retry."); return
        }
        inbox = c
        setBluetooth(.pairing, text: "Checking secure Bluetooth. Approve pairing if prompted.", timeout: 36,
                     timeoutText: "Bluetooth pairing did not complete. Tap Connect and approve the prompt.")
        if latest == nil { send(nil) } else { advance() }
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard device === p, inbox === c, bluetoothPhase == .pairing || bluetoothPhase == .ready else { return }
        busy = false
        if error != nil {
            pending.removeAll()
            latest = nil
            endBluetoothAttempt("Passport rejected the Bluetooth write" + errorSuffix(error) + ". Tap Connect and approve pairing.")
            return
        }
        if bluetoothPhase == .pairing { setBluetooth(.ready, text: "Passport connected securely") }
        if demoRunning { demoAcknowledgedWrites += 1 }
        advance()
    }
    func beginExternalCarDisplay() -> Bool {
        guard !externalCarActive, !routing, !demoRunning else { return false }
        externalCarActive = true
        send(nil)
        return true
    }
    func publishExternalCar(_ frame: Snapshot?) {
        guard externalCarActive else { return }
        send(frame)
    }
    func endExternalCarDisplay() {
        guard externalCarActive else { return }
        externalCarActive = false
        send(nil)
    }
    private func send(_ frame: Snapshot?) {
        latest = (Date(), frame)
        if frame == nil { pending.removeAll() }
        advance()
    }
    private func advance() {
        guard !busy, let p = device, let c = inbox else { return }
        if pending.isEmpty, let next = latest {
            latest = nil
            seq &+= 1
            if abs(next.0.timeIntervalSinceNow) < 3, let frame = next.1 {
                pending = Wire.packets(frame, seq: seq)
            } else {
                pending = [Wire.clear(seq)]
            }
        }
        if !pending.isEmpty {
            busy = true
            p.writeValue(pending.removeFirst(), for: c, type: .withResponse)
        }
    }
}

@main struct ViceGridApp: App {
    @StateObject private var link = PhoneLink()
    @StateObject private var car = CarDriveModel()
    @State private var importing = false
    @State private var roadsFile = false
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Form {
                    CarDrivePanel(model: car)
                    DisclosureGroup("试验性摩托算路（未配置服务）") {
                        DestinationPanel(link: link)
                    }.disabled(link.externalCarActive)
                    Section("1. Passport") {
                        Text(link.bluetooth)
                        Button("Connect nearby ViceGrid") { link.connect() }.disabled(link.ready || link.bluetooth == "Restarting Bluetooth…")
                    }
                    Section("屏幕联动测试") {
                        Button("发送模拟路线（约 14 秒）") { link.runScreenDemo() }
                            .disabled(!link.ready || link.routing || link.demoRunning || link.externalCarActive)
                        Text(link.demoStatus).font(.caption)
                    }
                    DisclosureGroup("开发测试工具（可选）") {
                        Text(link.routeName.isEmpty ? "Choose a GPX track or route." : link.routeName)
                        Button("Import GPX") { roadsFile = false; importing = true }
                        if link.hasRoute {
                            Button("Import road GeoJSON (optional)") { roadsFile = true; importing = true }
                            Text(link.streetStatus).font(.caption)
                        }
                        Text(link.gps)
                        if !link.overview.isEmpty {
                            Map(initialPosition: link.mapPosition, interactionModes: [.pan, .zoom]) {
                                MapPolyline(coordinates: link.overview).stroke(.purple, lineWidth: 4)
                            }
                            .id(link.overviewRevision)
                            .frame(height: 165)
                        }
                        if link.routing { Button("Stop navigation", role: .destructive) { link.stop() } }
                        else { Button("Start GPS guidance") { link.startRequest() }.disabled(!link.hasRoute || link.demoRunning || link.hasSelectedOnlineDestination) }
                    }
                    Section("On the device") {
                        Text("Hold UP to toggle PHONE mode. The Passport clears a stale route after 4.5 seconds. This follows an imported route; it does not reroute or check restrictions.")
                    }
                }.navigationTitle("Vice Grid")
                 .onAppear { car.connectDisplay(link) }
                 .fileImporter(isPresented: $importing, allowedContentTypes:
                    roadsFile ? [UTType(filenameExtension: "geojson") ?? .json, .json] :
                    [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { result in
                    if case .success(let url) = result {
                        if roadsFile { link.loadRoads(url) } else { link.load(url) }
                    }
                 }
            }
        }
    }
}


private struct DestinationPanel: View {
    @ObservedObject var link: PhoneLink
    @State private var query = ""
    @State private var matches: [MKMapItem] = []
    @State private var chosen: MKMapItem?
    @State private var searchMessage = ""
    @State private var searching = false
    var body: some View {
        Section("摩托目的地") {
            if !link.hasOnlineRouter {
                Text("当前构建未配置经过验证的摩托算路服务，不能开始实时导航。")
                    .foregroundStyle(.secondary)
            }
            TextField("输入城市和目的地", text: $query)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit(search)
                .disabled(link.routing)
            Button(searching ? "搜索中…" : "搜索目的地", action: search)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searching || link.routing)
            if !searchMessage.isEmpty { Text(searchMessage).font(.caption) }
            ForEach(Array(matches.enumerated()), id: \.offset) { _, item in
                Button {
                    chosen = item
                    matches = []
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.name ?? "目的地")
                        if let address = item.placemark.title { Text(address).font(.caption) }
                    }
                }.disabled(link.routing)
            }
            if let chosen {
                Text("目的地：\(chosen.name ?? "已选地点")")
                if link.routing {
                    Button("取消或停止", role: .destructive) { link.stop() }
                } else if link.onlinePreviewReady {
                    if let meters = link.onlinePreviewMeters {
                        Text("路线距离：\((meters / 1_000).formatted(.number.precision(.fractionLength(1)))) 公里")
                            .font(.caption)
                    }
                    Map(initialPosition: .automatic, interactionModes: [.pan, .zoom]) {
                        MapPolyline(coordinates: link.overview).stroke(.purple, lineWidth: 4)
                    }
                    .id(link.overviewRevision)
                    .frame(height: 195)
                    Button("开始摩托导航") { link.startPlannedNavigation() }
                        .disabled(link.demoRunning)
                    Button("取消这条路线") { link.stop() }
                } else {
                    Button("规划摩托路线") {
                        let p = chosen.placemark.coordinate
                        link.planOnline(.init(name: chosen.name ?? "已选地点",
                                              coordinate: .init(lat: p.latitude, lon: p.longitude)))
                    }
                    .disabled(!link.hasOnlineRouter || link.demoRunning)
                }
            }
            Text(link.gps).font(.caption)
            Text("地点搜索由 Apple 地图提供。开始算路时，起点和终点会发送给配置的摩托路线服务。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func search() {
        guard !searching, !link.routing else { return }
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if link.onlinePreviewReady { link.stop() }
        searching = true; matches = []; chosen = nil; searchMessage = ""
        Task { @MainActor in
            defer { searching = false }
            do {
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = name
                let result = try await MKLocalSearch(request: request).start()
                matches = Array(result.mapItems.prefix(6))
                if matches.isEmpty { searchMessage = "没有找到，试试加上城市或街道名。" }
            } catch { searchMessage = "地点搜索失败，请检查网络后再试。" }
        }
    }
}
