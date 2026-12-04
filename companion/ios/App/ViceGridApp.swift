import CoreBluetooth
import CoreLocation
import SwiftUI
import MapKit
import UniformTypeIdentifiers

final class PhoneLink: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate, CLLocationManagerDelegate {
    @Published private(set) var gps = "Import a GPX route"
    @Published private(set) var bluetooth = "Bluetooth starting"
    @Published private(set) var routing = false
    @Published private(set) var hasRoute = false
    @Published private(set) var ready = false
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
    func start() {
        guard hasRoute, !routing else { return }
        switch phoneGPS.authorizationStatus {
        case .notDetermined: phoneGPS.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: beginGPS()
        default: gps = "Allow location in iPhone Settings."
        }
    }
    private func beginGPS() {
        routing = true; gps = "Waiting for GPS"
        phoneGPS.allowsBackgroundLocationUpdates = true
        phoneGPS.showsBackgroundLocationIndicator = true
        phoneGPS.startUpdatingLocation()
    }
    func stop() {
        routing = false
        phoneGPS.stopUpdatingLocation()
        phoneGPS.allowsBackgroundLocationUpdates = false
        gps = "Route stopped"
        send(nil)
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if hasRoute && !routing && gps == "Waiting for location permission" &&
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
        let next = route?.update(sample)
        gps = next.map { "Next maneuver: \(Int($0.next.rounded())) m" } ?? "GPS weak or off route"
        send(next)
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        gps = "GPS unavailable"
        send(nil)
    }
    func connect() {
        askedToLink = true
        scan()
    }
    private func scan() {
        guard askedToLink, device == nil, radio.state == .poweredOn else { return }
        bluetooth = "Looking for ViceGrid"
        radio.scanForPeripherals(withServices: [service])
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { bluetooth = "Ready to connect"; scan() }
        else { ready = false; bluetooth = "Bluetooth unavailable" }
    }
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
            device = p; p.delegate = self; askedToLink = true
            if p.state == .connected { p.discoverServices([service]) }
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard askedToLink, device == nil else { return }
        device = p
        radio.stopScan()
        bluetooth = "Connecting"
        radio.connect(p)
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        p.delegate = self; p.discoverServices([service])
        bluetooth = "Discovering navigation service"
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { drop() }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { drop() }
    private func drop() {
        device = nil; inbox = nil; ready = false; pending = []; busy = false
        bluetooth = "Disconnected"
        scan()
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let found = p.services?.first(where: { $0.uuid == service }) else {
            radio.cancelPeripheralConnection(p); return
        }
        p.discoverCharacteristics([write], for: found)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor svc: CBService, error: Error?) {
        guard let c = svc.characteristics?.first(where: { $0.uuid == write && $0.properties.contains(.write) }) else {
            radio.cancelPeripheralConnection(p); return
        }
        inbox = c; ready = true; bluetooth = "Passport connected"
        if latest == nil { send(nil) } else { advance() }
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        busy = false
        if error != nil {
            pending.removeAll()
            bluetooth = "Write rejected; unlock iPhone and check Bluetooth pairing"
            latest = nil
            return
        }
        bluetooth = "Passport connected"
        advance()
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
    @State private var importing = false
    @State private var roadsFile = false
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Form {
                    Section("1. Passport") {
                        Text(link.bluetooth)
                        Button("Connect nearby ViceGrid") { link.connect() }
                    }
                    Section("2. Route") {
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
                            .id(link.routeName)
                            .frame(height: 165)
                        }
                        if link.routing { Button("Stop navigation", role: .destructive) { link.stop() } }
                        else { Button("Start GPS guidance") { link.startRequest() }.disabled(!link.hasRoute) }
                    }
                    Section("On the device") {
                        Text("Hold UP to toggle PHONE mode. The Passport clears a stale route after 4.5 seconds. This follows an imported route; it does not reroute or check restrictions.")
                    }
                }.navigationTitle("Vice Grid")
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
