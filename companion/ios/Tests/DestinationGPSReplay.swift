import CoreLocation
import Foundation

private actor ReplayRouter: RideRouting {
    private(set) var starts: [RideCoordinate] = []
    private let end = RideCoordinate(lat: 34.851, lon: 117.322)
    func route(from origin: RideCoordinate, to destination: RideCoordinate) async throws -> RidePlan {
        starts.append(origin)
        let corner = RideCoordinate(lat: destination.lat, lon: origin.lon)
        precondition(destination == end)
        return .init(points: [origin, corner, destination], distanceMeters: 300,
                     cues: [.init(shapeIndex: 1, kind: 2)])
    }
}

@main struct DestinationGPSReplay {
    static func main() async throws {
        let first = RideCoordinate(lat: 34.850, lon: 117.320)
        let wrong = RideCoordinate(lat: 34.849, lon: 117.3205)
        let destination = RideDestination(name: "Fixture junction", coordinate: .init(lat: 34.851, lon: 117.322))
        let provider = ReplayRouter()
        let planner = RidePlanner(provider: provider)
        let base = Date().addingTimeInterval(-4)
        func fix(_ p: RideCoordinate, _ second: Double, accuracy: Double = 8) -> RideFix {
            .init(coordinate: p, horizontalAccuracy: accuracy, at: base.addingTimeInterval(second))
        }
        func location(_ fix: RideFix) -> CLLocation {
            .init(coordinate: .init(latitude: fix.coordinate.lat, longitude: fix.coordinate.lon),
                  altitude: 15, horizontalAccuracy: fix.horizontalAccuracy,
                  verticalAccuracy: 8, course: 0, speed: 11, timestamp: fix.at)
        }
        func route(_ result: RidePlan) throws -> Route {
            let path = result.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            return try Route(path, suppliedTurns: result.cues)
        }
        let start = fix(first, 0)
        var current = try route(try await planner.route(to: destination, from: start, now: start.at))
        let good = fix(.init(lat: 34.85045, lon: 117.320), 1)
        guard let tick = current.update(location(good)) else { fatalError("Valid fix produced no guidance") }
        precondition(tick.turn == .right && (55...68).contains(tick.next))
        let wire = Wire.packets(tick, seq: 1)
        precondition(wire[0][3] == Turn.right.rawValue && wire.last == Data([0x73, 1]))
        var gate = RideDeviationGate()
        let bad = fix(wrong, 1.2, accuracy: 80)
        precondition(current.update(location(bad)) == nil)
        precondition(gate.observe(bad, match: .unknown, now: bad.at) == .clearGuidance)
        for stamp in [1.5, 2.4, 4.6] {
            let p = fix(wrong, stamp)
            precondition(current.update(location(p)) == nil)
            let expected: RideDeviationGate.Action = stamp == 4.6 ? .requestReroute : .clearGuidance
            precondition(gate.observe(p, match: .offRoute, now: p.at) == expected)
        }
        let reroute = fix(wrong, 4.6)
        current = try route(try await planner.route(to: destination, from: reroute, now: reroute.at))
        guard let after = current.update(location(reroute)) else { fatalError("Reroute never recovered guidance") }
        precondition(after.turn == .right && after.next > 190)
        let expired = fix(wrong, -9)
        precondition(current.update(location(expired)) == nil)
        precondition(gate.observe(expired, match: .unknown, now: base) == .clearGuidance)
        precondition(Wire.clear(2) == Data([0x74, 2]))
        let starts = await provider.starts
        precondition(starts == [first, wrong])
        print("GPS → named destination → turn packet → one missed-turn reroute → restored guidance → stale clear PASS")
    }
}
