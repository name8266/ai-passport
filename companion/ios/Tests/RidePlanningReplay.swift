import Foundation

private actor FixtureRouter: RideRouting {
    private(set) var calls: [RideCoordinate] = []
    func route(from origin: RideCoordinate, to destination: RideCoordinate) async throws -> RidePlan {
        calls.append(origin)
        return RidePlan(points: [origin, destination], distanceMeters: 120)
    }
}

@main struct RidePlanningReplay {
    static func main() async throws {
        let provider = FixtureRouter()
        let planner = RidePlanner(provider: provider)
        let base = Date(timeIntervalSince1970: 1000)
        let start = RideCoordinate(lat: 34.85, lon: 117.32)
        let deviation = RideCoordinate(lat: 34.8501, lon: 117.321)
        let destination = RideDestination(name: "Public test destination", coordinate: .init(lat: 34.849, lon: 117.321))
        func fix(_ sec: Int, _ coordinate: RideCoordinate = deviation, accuracy: Double = 8) -> RideFix {
            .init(coordinate: coordinate, horizontalAccuracy: accuracy, at: base.addingTimeInterval(Double(sec)))
        }
        let initial = try await planner.route(to: destination, from: fix(0, start), now: base)
        precondition(initial.points == [start, destination.coordinate])
        var gate = RideDeviationGate()
        func step(_ sample: RideFix, _ match: RideDeviationGate.Match, delayedBy: Double = 0) -> RideDeviationGate.Action {
            gate.observe(sample, match: match, now: sample.at.addingTimeInterval(delayedBy))
        }
        precondition(step(fix(1), .onRoute) == .keepGuidance)
        precondition(step(fix(2), .offRoute) == .clearGuidance)
        precondition(step(fix(2), .offRoute) == .clearGuidance) // duplicate
        precondition(step(fix(3, accuracy: 100), .offRoute) == .clearGuidance)
        precondition(step(fix(4), .offRoute) == .clearGuidance)
        precondition(step(fix(5), .offRoute) == .clearGuidance)
        precondition(step(fix(7), .offRoute) == .requestReroute)
        let replanned = try await planner.route(to: destination, from: fix(7), now: fix(7).at)
        precondition(replanned.points == [deviation, destination.coordinate])
        precondition(step(fix(8), .offRoute) == .clearGuidance)
        precondition(step(fix(9), .offRoute) == .clearGuidance)
        precondition(step(fix(11), .offRoute) == .clearGuidance) // backoff
        precondition(step(fix(12), .onRoute) == .keepGuidance)
        precondition(step(fix(13), .onRoute, delayedBy: 7) == .clearGuidance) // stale
        do {
            _ = try await planner.route(to: destination, from: fix(13), now: fix(19).at)
            fatalError("Stale GPS unexpectedly planned a route")
        } catch RidePlanningError.inadequateGPS {}
        let origins = await provider.calls
        precondition(origins == [start, deviation])
        print("Destination-first route, one reroute, weak/duplicate/stale GPS, and reroute backoff PASS")
    }
}
