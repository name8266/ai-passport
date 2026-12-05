import CoreBluetooth
import CoreLocation
import SwiftUI
import MapKit
import UniformTypeIdentifiers
import UIKit

final class PhoneLink: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate, CLLocationManagerDelegate {
    @Published private(set) var gps = "请选择目的地"
    @Published private(set) var overviewRevision = UUID()
    @Published private(set) var onlinePreviewReady = false
    @Published private(set) var onlinePreviewMeters: Double?
    private var planningPreview = false
    private var waitingForLocationPermission = false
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
    private static let passportOptInKey = "passport.bluetooth-opt-in.v1"
    @Published private(set) var passportEnabled = UserDefaults.standard.bool(forKey: PhoneLink.passportOptInKey)
    @Published private(set) var bluetooth = "未启用 Passport 联动"
    @Published private(set) var routing = false
    @Published private(set) var hasRoute = false
    @Published private(set) var ready = false
    @Published private(set) var demoRunning = false
    @Published private(set) var externalCarActive = false
    @Published private(set) var demoStatus = "仅发送模拟路线，不读取 GPS。"
    private var demoAcknowledgedWrites = 0
    private var demoTask: Task<Void, Never>?
    @Published private(set) var routeName = ""
    @Published private(set) var overview: [CLLocationCoordinate2D] = []
    @Published private(set) var mapPosition: MapCameraPosition = .automatic
    @Published private(set) var streetStatus = "未导入周边道路"
    private var radio: CBCentralManager?
    private var phoneGPS = CLLocationManager()
    private var device: CBPeripheral?
    private var inbox: CBCharacteristic?
    private var versionCharacteristic: CBCharacteristic?
    private var protocolVersion: UInt8 = 1
    private var route: Route?
    private var seq: UInt8 = 0
    private var pending: [Data] = []
    private var latest: (TimeInterval, Snapshot?)?
    private var batchStartedAt: TimeInterval?
    private var inFlight: BLEFrameWindow.Write?
    private var busy = false
    private enum BluetoothPhase {
        case idle, starting, scanning, connecting, discovering, pairing, ready

        var displayName: String {
            switch self {
            case .idle: return "等待连接"
            case .starting: return "启动蓝牙"
            case .scanning: return "查找设备"
            case .connecting: return "建立连接"
            case .discovering: return "检查导航服务"
            case .pairing: return "安全配对"
            case .ready: return "导航联动"
            }
        }
    }
    @Published private(set) var explicitRestart = false
    private func errorSuffix(_ error: Error?) -> String {
        guard let e = error as NSError? else { return "" }
        return " (\(e.domain) \(e.code))"
    }
    private var bluetoothPhase: BluetoothPhase = .idle
    var connecting: Bool { bluetoothPhase != .idle && bluetoothPhase != .ready || explicitRestart }
    var connectedCapability: String {
        switch protocolVersion {
        case 4: return "周边地名"
        case 3: return "周边地物"
        default: return "导航路线"
        }
    }
    private var bluetoothToken = UUID()
    private var askedToLink = false
    private let service = CBUUID(string: Wire.service)
    private let write = CBUUID(string: Wire.write)
    private let capability = CBUUID(string: Wire.capability)

    override init() {
        super.init()
        phoneGPS.delegate = self
        phoneGPS.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        phoneGPS.distanceFilter = kCLDistanceFilterNone
        phoneGPS.activityType = .automotiveNavigation
        phoneGPS.pausesLocationUpdatesAutomatically = false
        // A stored choice means the user previously tapped Connect. Instantiate
        // now to receive CoreBluetooth state restoration with the same identifier.
        if passportEnabled { prepareRadio() }
    }
    private func prepareRadio() {
        guard passportEnabled, radio == nil else { return }
        setBluetooth(.starting, text: "正在启动蓝牙…")
        radio = CBCentralManager(delegate: self, queue: .main,
                                 options: [CBCentralManagerOptionRestoreIdentifierKey: "vice-grid-central"])
    }
    func stopUsingPassport() {
        guard passportEnabled else { return }
        passportEnabled = false
        UserDefaults.standard.set(false, forKey: Self.passportOptInKey)
        askedToLink = false
        explicitRestart = false
        demoTask?.cancel()
        demoTask = nil
        demoRunning = false
        demoStatus = "仅发送模拟路线，不读取定位。"
        // Drop local transport and ignore queued callbacks before asking Core
        // Bluetooth to disconnect. System pairing and navigation stay intact.
        let previousRadio = radio, previousDevice = device
        radio = nil
        previousRadio?.delegate = nil
        latest = nil
        clearLink()
        setBluetooth(.idle, text: "未启用 Passport 联动")
        previousRadio?.stopScan()
        if let previousDevice, previousDevice.state != .disconnected {
            previousRadio?.cancelPeripheralConnection(previousDevice)
        }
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
            streetStatus = "未导入周边道路"
            hasRoute = true
            gps = "路线已就绪"
        } catch let error as RouteError {
            gps = error.localizedDescription
        } catch {
            gps = "无法读取路线文件，请检查文件后再试。"
        }
    }
    func loadRoads(_ url: URL) {
        guard let origin = route?.origin else { return }
        do {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 8_000_000 else { throw RouteError.tooLarge }
            route?.roads = try RoadLayer(data: Data(contentsOf: url, options: .mappedIfSafe), origin: origin)
            streetStatus = "已加载本地道路"
        } catch { streetStatus = "无法读取道路 GeoJSON 文件" }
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
        case .notDetermined:
            waitingForLocationPermission = true
            gps = "等待授予定位权限…"
            phoneGPS.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: beginGPS()
        default: gps = "请在 iPhone 的「设置」中允许定位。"
        }
    }
    private func beginGPS() {
        waitingForLocationPermission = false
        routing = true; gps = "正在等待定位…"
        phoneGPS.allowsBackgroundLocationUpdates = !planningPreview
        phoneGPS.showsBackgroundLocationIndicator = !planningPreview
        phoneGPS.startUpdatingLocation()
    }
    func stop() {
        waitingForLocationPermission = false
        routing = false
        onlineTask?.cancel()
        onlineTask = nil
        routeGeneration = UUID()
        planningPreview = false; onlinePreviewReady = false; onlinePreviewMeters = nil
        if activeDestination != nil { route = nil; overview = []; hasRoute = false }
        activeDestination = nil
        phoneGPS.stopUpdatingLocation()
        phoneGPS.allowsBackgroundLocationUpdates = false
        gps = "导航已停止"
        send(nil)
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waitingForLocationPermission, (hasRoute || activeDestination != nil), !routing else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: beginGPS()
        case .restricted, .denied:
            waitingForLocationPermission = false
            gps = "请在 iPhone 的「设置」中允许定位。"
        default: break
        }
    }
    func startRequest() { start() }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard routing, let sample = locations.last else { return }
        guard let destination = activeDestination else {
            let next = route?.update(sample)
            gps = next.map { "下一步指引：\(Int($0.next.rounded())) 米" } ?? "定位信号弱或已偏离路线"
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
                let reason = (error as? LocalizedError)?.errorDescription ?? "请检查网络后再试。"
                self.gps = "算路失败：\(reason)"
            }
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        gps = "暂时无法定位"
        send(nil)
    }
    // This bench sends a synthetic right turn through the normal BLE path.
    // Silence exercises the Passport's own watchdog, rather than faking a clear.
    func runScreenDemo() {
        guard ready, !routing, !demoRunning, !externalCarActive else { return }
        demoRunning = true
        demoAcknowledgedWrites = 0
        demoTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.demoRunning = false
                    self.demoTask = nil
                }
            }
            for distance in [160.0, 120.0, 80.0] {
                guard !Task.isCancelled else { return }
                guard self.ready else { self.demoStatus = "演示中断：蓝牙已断开。"; return }
                self.demoStatus = "模拟右转：\(Int(distance)) 米"
                self.send(self.demoFrame(distance: distance))
                try? await Task.sleep(nanoseconds: 1_600_000_000)
            }
            guard !Task.isCancelled else { return }
            guard self.ready else { self.demoStatus = "演示中断：蓝牙已断开。"; return }
            self.demoStatus = "暂停 6 秒：请看 Passport 是否清掉旧箭头。"
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            guard self.ready else { self.demoStatus = "演示中断：蓝牙已断开。"; return }
            self.demoStatus = "恢复信号：请看是否重新显示右转 55 米。"
            self.send(self.demoFrame(distance: 55))
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            guard self.ready else { self.demoStatus = "演示中断：蓝牙已断开。"; return }
            self.send(nil)
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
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
        radio?.stopScan()
        setBluetooth(.idle, text: message)
        if let device { radio?.cancelPeripheralConnection(device) }
    }
    func connect() {
        guard bluetoothPhase != .ready else { return }
        if !passportEnabled {
            passportEnabled = true
            UserDefaults.standard.set(true, forKey: Self.passportOptInKey)
        }
        askedToLink = true
        prepareRadio()
        guard let radio else { return }
        guard radio.state == .poweredOn else {
            centralManagerDidUpdateState(radio)
            return
        }
        if let device, device.state != .disconnected {
            guard !explicitRestart else { return }
            explicitRestart = true
            setBluetooth(.idle, text: "正在重新连接蓝牙…", timeout: 5,
                         timeoutText: "重连失败，请退出并重新打开 Vice Grid。")
            radio.cancelPeripheralConnection(device)
            return
        }
        clearLink()
        scan()
    }
    private func scan() {
        guard passportEnabled, let radio, askedToLink, device == nil, radio.state == .poweredOn else { return }
        radio.stopScan()
        setBluetooth(.scanning, text: "正在查找 Passport…", timeout: 12,
                     timeoutText: "未找到 Passport。请靠近设备，再点「连接 Passport」重试。")
        radio.scanForPeripherals(withServices: [service])
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard passportEnabled, central === radio else { return }
        switch central.state {
        case .poweredOn:
            if let device, askedToLink, bluetoothPhase == .starting || bluetoothPhase == .idle {
                continueRestoredConnection(device)
            } else if device == nil, askedToLink { scan() }
            else if device == nil { setBluetooth(.idle, text: "可以连接 Passport") }
        case .unknown:
            if device == nil { setBluetooth(.starting, text: "正在启动蓝牙…") }
        case .resetting:
            clearLink()
            explicitRestart = false
            setBluetooth(.starting, text: "蓝牙正在恢复…")
        case .unauthorized:
            askedToLink = false
            explicitRestart = false
            clearLink()
            setBluetooth(.idle, text: "请在 iPhone 的「设置」中允许 Vice Grid 使用蓝牙。")
        case .poweredOff:
            explicitRestart = false
            clearLink()
            setBluetooth(.idle, text: "请打开 iPhone 蓝牙。")
        default:
            askedToLink = false
            explicitRestart = false
            clearLink()
            setBluetooth(.idle, text: "蓝牙暂不可用")
        }
    }
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard passportEnabled, central === radio, device == nil else { return }
        let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]
        if let p = peripherals?.first(where: { $0.state == .connected || $0.state == .connecting }) {
            device = p
            p.delegate = self
            askedToLink = true
            if central.state == .poweredOn { continueRestoredConnection(p) }
        } else if let services = dict[CBCentralManagerRestoredStateScanServicesKey] as? [CBUUID],
                  services.contains(service) {
            askedToLink = true
            if central.state == .poweredOn { scan() }
        }
    }
    private func continueRestoredConnection(_ peripheral: CBPeripheral) {
        radio?.stopScan()
        switch peripheral.state {
        case .connected: discover(peripheral)
        case .connecting: showConnecting()
        default: clearLink(); scan()
        }
    }
    private func showConnecting() {
        setBluetooth(.connecting, text: "已找到 Passport，正在连接…", timeout: 12,
                     timeoutText: "已找到 Passport，但连接超时。请点「连接 Passport」重试。")
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard passportEnabled, central === radio, askedToLink,
              bluetoothPhase == .scanning, device == nil else { return }
        device = p; p.delegate = self
        central.stopScan()
        showConnecting()
        if p.state == .connected { discover(p) }
        else { central.connect(p) }
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard passportEnabled, central === radio, device === p else { return }
        // CoreBluetooth can deliver a late/duplicate success after restoration
        // already advanced this peripheral to discovery or secure GATT.
        // An out-of-order callback is not permission to cancel the active link.
        guard askedToLink, !explicitRestart, bluetoothPhase == .connecting else { return }
        discover(p)
    }
    private func discover(_ p: CBPeripheral) {
        p.delegate = self
        setBluetooth(.discovering, text: "正在检查导航服务…", timeout: 8,
                     timeoutText: "蓝牙已连接，但导航服务无响应。请点「连接 Passport」重试。")
        p.discoverServices([service])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard passportEnabled, central === radio, device === p else { return }
        let restarting = askedToLink && explicitRestart
        explicitRestart = false
        clearLink()
        if restarting { scan() }
        else if askedToLink {
            endBluetoothAttempt("蓝牙连接失败" + errorSuffix(error) + "。请点「连接 Passport」重试。")
        }
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard passportEnabled, central === radio, device === p else { return }
        let phase = bluetoothPhase
        let restart = askedToLink && (explicitRestart || phase == .ready)
        explicitRestart = false
        clearLink()
        if restart { scan() }
        else if askedToLink {
            endBluetoothAttempt("蓝牙在\(phase.displayName)时断开" + errorSuffix(error) + "。请点「连接 Passport」重试。")
        }
    }
    private func clearLink() {
        device?.delegate = nil
        device = nil; inbox = nil; versionCharacteristic = nil; protocolVersion = 1
        ready = false; pending = []; busy = false
        batchStartedAt = nil; inFlight = nil
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard device === p, bluetoothPhase == .discovering else { return }
        guard error == nil, let found = p.services?.first(where: { $0.uuid == service }) else {
            endBluetoothAttempt("Passport 导航服务不可用" + errorSuffix(error) + "。请点「连接 Passport」重试。"); return
        }
        p.discoverCharacteristics([write, capability], for: found)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor svc: CBService, error: Error?) {
        guard device === p, bluetoothPhase == .discovering else { return }
        guard error == nil, let c = svc.characteristics?.first(where: { $0.uuid == write && $0.properties.contains(.write) }) else {
            endBluetoothAttempt("Passport 导航数据通道不可用" + errorSuffix(error) + "。请点「连接 Passport」重试。"); return
        }
        inbox = c
        if let version = svc.characteristics?.first(where: { $0.uuid == capability && $0.properties.contains(.read) }) {
            versionCharacteristic = version
            p.readValue(for: version)
            // Fall back to the legacy contract without cancelling the BLE link.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak p] in
                guard let self, let p, self.device === p, self.versionCharacteristic === version,
                      self.bluetoothPhase == .discovering else { return }
                self.startSecureWrites()
            }
        } else {
            startSecureWrites()
        }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard device === p, bluetoothPhase == .discovering, versionCharacteristic === c else { return }
        if error == nil { protocolVersion = Wire.version(c.value) }
        startSecureWrites()
    }
    private func startSecureWrites() {
        versionCharacteristic = nil
        setBluetooth(.pairing, text: "正在检查蓝牙安全连接。如弹出配对请求，请确认。", timeout: 36,
                     timeoutText: "蓝牙未完成配对。请重新连接，并确认配对请求。")
        if latest == nil { send(nil) } else { advance() }
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard device === p, inbox === c, bluetoothPhase == .pairing || bluetoothPhase == .ready else { return }
        busy = false
        let completed = inFlight
        inFlight = nil
        if let failure = error as NSError? {
            let now = ProcessInfo.processInfo.systemUptime
            if bluetoothPhase == .ready, failure.domain == CBATTErrorDomain,
               failure.code == CBATTError.Code.invalidAttributeValueLength.rawValue,
               let completed, BLEFrameWindow.isExpiredContinuation(completed, now: now) {
                pending.removeAll()
                batchStartedAt = nil
                if latest == nil { latest = (now,nil) }
                advance()
                return
            }
            pending.removeAll()
            batchStartedAt = nil
            latest = nil
            endBluetoothAttempt("Passport 未接收蓝牙数据" + errorSuffix(error) + "。请重新连接，若弹出配对请求，请确认。")
            return
        }
        if bluetoothPhase == .pairing { setBluetooth(.ready, text: "Passport 已安全连接") }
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
        guard passportEnabled else { return }
        latest = (ProcessInfo.processInfo.systemUptime, frame)
        if frame == nil { pending.removeAll(); batchStartedAt = nil }
        advance()
    }
    private func advance() {
        guard passportEnabled, !busy, bluetoothPhase == .pairing || bluetoothPhase == .ready,
              let p = device, let c = inbox else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !pending.isEmpty, let start = batchStartedAt, !BLEFrameWindow.shouldContinue(started: start, now: now) {
            pending.removeAll()
            batchStartedAt = nil
            if latest == nil { latest = (now,nil) }
        }
        if pending.isEmpty, let next = latest {
            latest = nil
            batchStartedAt = now
            seq &+= 1
            if BLEFrameWindow.isRecent(created: next.0, now: now), let frame = next.1 {
                if frame.turn == .mapOnly && protocolVersion < 2 {
                    // On a legacy Passport, never submit an unsupported turn and
                    // trigger an ATT error. Allow existing data to time out.
                    if bluetoothPhase == .pairing { pending = [Wire.clear(seq)] }
                } else {
                    pending = Wire.packets(frame, seq: seq, version: protocolVersion)
                }
            } else {
                pending = [Wire.clear(seq)]
            }
        }
        if !pending.isEmpty {
            let packet = pending.removeFirst()
            busy = true
            inFlight = .init(code: packet.first ?? 0, batchStartedAt: batchStartedAt ?? now)
            p.writeValue(packet, for: c, type: .withResponse)
        } else {
            batchStartedAt = nil
        }
    }
}

@main struct ViceGridApp: App {
    @StateObject private var link = PhoneLink()
    @StateObject private var car = CarDriveModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ViceGridShell(link: link, car: car)
                .preferredColorScheme(.dark)
                .onAppear { car.connectDisplay(link) }
                .onChange(of:scenePhase,initial:true) { _, scene in
                    car.setForegroundForSimulation(scene != .background)
                    UIApplication.shared.isIdleTimerDisabled = scene == .active && car.driving && car.simulating
                }
                .onChange(of:car.simulating) { _, simulated in
                    UIApplication.shared.isIdleTimerDisabled = scenePhase == .active && car.driving && simulated
                }
        }
    }
}

struct DestinationPanel: View {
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
