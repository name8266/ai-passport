import CoreLocation
import Foundation

enum Turn: UInt8 { case straight, left, right, arrive, mapOnly
    // AMap uses distinct icons for instructions such as roundabouts and keeping
    // left. Do not turn those into misleading left/right arrows or clear the map.
    static func amap(_ icon: Int?) -> Self {
        switch icon {
        case 2, 4: return .left
        case 3, 5: return .right
        case 9, 20: return .straight
        default: return .mapOnly
        }
    }
}
struct Vec {
    var x: Double
    var y: Double
    static func - (a: Self, b: Self) -> Self { .init(x: a.x - b.x, y: a.y - b.y) }
    static func + (a: Self, b: Self) -> Self { .init(x: a.x + b.x, y: a.y + b.y) }
    static func * (a: Self, b: Double) -> Self { .init(x: a.x * b, y: a.y * b) }
    var length: Double { hypot(x, y) }
    func dot(_ b: Self) -> Double { x * b.x + y * b.y }
}
struct Snapshot {
    let points: [Vec]
    let turn: Turn
    let next: Double
    let remaining: Double
    let course: Double
    let speed: Double?
    let progress: Double
    let streets: [Street]
    var mapFeatures: [MapFeature] = []
}
enum RouteError: LocalizedError {
    case invalidGPX, tooLarge, multipleTracks, unsupportedInstructions
    var errorDescription: String? {
        switch self {
        case .invalidGPX: return "这个 GPX 文件没有可用的路线。"
        case .tooLarge: return "文件大小超出导入限制，请导出较小的文件。"
        case .multipleTracks: return "每个 GPX 文件请只导出一条连续轨迹或路线。"
        case .unsupportedInstructions: return "这条路线包含设备无法准确显示的转向指引。"
        }
    }
}
final class GPX: NSObject, XMLParserDelegate {
    private(set) var coordinates: [CLLocationCoordinate2D] = []
    private var sections = 0
    private var failed: RouteError?
    static func read(_ data: Data) throws -> [CLLocationCoordinate2D] {
        guard data.count <= 5_000_000 else { throw RouteError.tooLarge }
        let reader = GPX()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let ok = parser.parse()
        if let problem = reader.failed { throw problem }
        guard ok, reader.coordinates.count >= 2 else { throw RouteError.invalidGPX }
        return reader.coordinates
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        let tag = name.split(separator: ":").last.map(String.init) ?? name
        if tag == "trkseg" || tag == "rte" {
            sections += 1
            if sections > 1 { failed = .multipleTracks; parser.abortParsing() }
        }
        guard tag == "trkpt" || tag == "rtept",
              let lat = a["lat"].flatMap(Double.init), let lon = a["lon"].flatMap(Double.init),
              lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return }
        if coordinates.count >= 15000 { failed = .tooLarge; parser.abortParsing(); return }
        coordinates.append(.init(latitude: lat, longitude: lon))
    }
}
struct Route {
    let origin: CLLocationCoordinate2D
    private let points: [Vec]
    private let distance: [Double]
    private let turnAt: [(index: Int, turn: Turn)]
    var roads: RoadLayer?
    private var along: Double?
    private var lastSample: Date?
    let total: Double
    init(_ coordinates: [CLLocationCoordinate2D], suppliedTurns: [RideCue]? = nil) throws {
        guard let origin = coordinates.first else { throw RouteError.invalidGPX }
        self.origin = origin
        var points: [Vec] = []
        var dist: [Double] = []
        var lookup: [Int] = []
        for c in coordinates {
            let p = Self.project(c, from: origin)
            let leg = points.last.map { (p - $0).length } ?? 0
            if !points.isEmpty && leg < 2 { lookup.append(points.count - 1); continue }
            points.append(p); dist.append((dist.last ?? 0) + leg)
            lookup.append(points.count - 1)
        }
        guard points.count >= 2, let last = dist.last, last >= 8 else { throw RouteError.invalidGPX }
        self.points = points; self.distance = dist; total = last
        var turns: [(Int, Turn)] = []
        if let suppliedTurns {
            for cue in suppliedTurns {
                guard lookup.indices.contains(cue.shapeIndex), let turn = Turn(rawValue: cue.kind) else {
                    throw RouteError.unsupportedInstructions
                }
                if turn == .left || turn == .right { turns.append((lookup[cue.shapeIndex], turn)) }
            }
        } else {
        for i in 1..<(points.count - 1) {
            let a = points[i] - points[i - 1], b = points[i + 1] - points[i]
            let angle = atan2(a.x * b.y - a.y * b.x, a.dot(b)) * 180 / .pi
            if abs(angle) >= 25 { turns.append((i, angle > 0 ? .right : .left)) }
        }
        }
        self.turnAt = turns
    }
    static func project(_ c: CLLocationCoordinate2D, from o: CLLocationCoordinate2D) -> Vec {
        let longitude = (c.longitude - o.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
        return .init(x: longitude * 111_195 * cos(o.latitude * .pi / 180),
                     y: (o.latitude - c.latitude) * 111_195)
    }
    mutating func update(_ location: CLLocation) -> Snapshot? {
        let p = Self.project(location.coordinate, from: origin)
        guard p.x.isFinite, p.y.isFinite, location.horizontalAccuracy >= 0,
              location.horizontalAccuracy < 45, abs(location.timestamp.timeIntervalSinceNow) < 6 else { return nil }
        var best: (gap: Double, meters: Double, i: Int, snapped: Vec)?
        let previous = along
        let elapsed = lastSample.map { max(0, location.timestamp.timeIntervalSince($0)) } ?? 0
        for i in 0..<(points.count - 1) {
            if let previous,
               (distance[i + 1] < previous - 65 || distance[i] > previous + max(120, 55 * elapsed)) { continue }
            let a = points[i], delta = points[i + 1] - a
            let t = min(1, max(0, (p - a).dot(delta) / delta.dot(delta)))
            let on = a + delta * t
            let score = (on - p).length
            if best.map({score < $0.gap}) ?? true { best = (score, distance[i] + delta.length * t, i, on) }
        }
        guard let match = best, match.gap <= max(32, location.horizontalAccuracy * 1.25) else { return nil }
        along = match.meters; lastSample = location.timestamp
        let left = total - match.meters
        let nextTurn = turnAt.first { distance[$0.index] - match.meters > 5 }
        let turn = nextTurn?.turn ?? (left < 35 ? .arrive : .straight)
        let next = nextTurn.map { distance[$0.index] - match.meters } ?? left
        let leg = points[match.i + 1] - points[match.i]
        let inferred = atan2(leg.x, -leg.y) * 180 / .pi
        let heading = location.course >= 0 && location.speed >= 1 ? location.course : inferred
        let course = (heading + 360).truncatingRemainder(dividingBy: 360)
        // Keep the next visible bends first, within a bounded distance and packet budget.
        var view = [match.snapped - p]
        let limit = 850.0
        for j in (match.i + 1)..<points.count {
            if distance[j] - match.meters > limit {
                let a = points[j - 1], b = points[j]
                let t = (match.meters + limit - distance[j - 1]) / (distance[j] - distance[j - 1])
                view.append(a + (b - a) * min(1, max(0, t)) - p)
                break
            }
            if j == points.count - 1 || (points[j] - p - view.last!).length >= 7 {
                view.append(points[j] - p)
            }
        }
        // Remove near-collinear samples without replacing real corners. If
        // a very twisty route exceeds the wire budget, retain its near prefix
        // rather than drawing a shortcut across the intervening streets.
        if view.count > 18 {
            let full = view
            var keep: Set<Int> = [0, full.count - 1]
            var ranges = [(0, full.count - 1)]
            while let (first, last) = ranges.popLast(), keep.count <= 18 {
                guard last - first > 1 else { continue }
                let d = full[last] - full[first], length2 = d.dot(d)
                var gap = 1.25, split: Int?
                for i in (first+1)..<last {
                    let offset = full[i] - full[first]
                    let t = length2 > 0 ? min(1, max(0, offset.dot(d)/length2)) : 0
                    let deviation = (offset-d*t).length
                    if deviation > gap { gap = deviation; split = i }
                }
                if let split {
                    keep.insert(split)
                    ranges.append((split, last))
                    ranges.append((first, split))
                }
            }
            view = keep.count <= 18 ? keep.sorted().map { full[$0] } : Array(full.prefix(18))
        }
        return .init(points: view, turn: turn, next: next, remaining: left, course: course,
                     speed: location.speed >= 0 ? location.speed * 3.6 : nil,
                     progress: match.meters / total * 100,
                     streets: roads?.near(p) ?? [])
    }
}
