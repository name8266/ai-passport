import Foundation

// The route engine is intentionally independent of CoreLocation, UI, and Bluetooth.
// Route providers must not be silently substituted with ordinary car routing.
struct RideCoordinate: Codable, Equatable, Sendable {
    let lat: Double
    let lon: Double
    var isValid: Bool { lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180 }
}
struct RideDestination: Equatable, Sendable {
    let name: String
    let coordinate: RideCoordinate
}
struct RideCue: Equatable, Sendable {
    let shapeIndex: Int
    let kind: UInt8  // Matches the Passport route protocol (left=1, right=2).
}
struct RidePlan: Equatable, Sendable {
    let points: [RideCoordinate]
    let distanceMeters: Double
    var cues: [RideCue]? = nil
}
protocol RideRouting: Sendable {
    func route(from origin: RideCoordinate, to destination: RideCoordinate) async throws -> RidePlan
}
enum RidePlanningError: LocalizedError {
    case invalidDestination, invalidResponse, inadequateGPS, activeRequest
    var errorDescription: String? {
        switch self {
        case .invalidDestination: return "Choose a valid destination."
        case .invalidResponse: return "The route provider returned no usable route."
        case .inadequateGPS: return "Wait for a recent, accurate location."
        case .activeRequest: return "A route request is already running."
        }
    }
}

struct RideFix: Sendable {
    let coordinate: RideCoordinate
    let horizontalAccuracy: Double
    let at: Date
    func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(at)
        return coordinate.isValid && horizontalAccuracy >= 0 && horizontalAccuracy <= 35 && age >= -1 && age <= 5
    }
}

// Matching is provided by the existing GPS route tracker. Unknown (e.g. weak
// GPS) means clear guidance; it is never evidence to replan. Timestamp checks
// prevent a batch of duplicate fixes from being counted as independent samples.
struct RideDeviationGate {
    enum Match: Equatable { case onRoute, offRoute, unknown }
    enum Action: Equatable { case keepGuidance, clearGuidance, requestReroute }
    private var firstMiss: Date?
    private var lastMiss: Date?
    private var misses = 0
    private var nextRequest: Date?
    mutating func observe(_ fix: RideFix, match: Match, now: Date) -> Action {
        guard fix.isFresh(at: now), match != .unknown else {
            clearMisses(); return .clearGuidance
        }
        if match == .onRoute { clearMisses(); return .keepGuidance }
        if let lastMiss, fix.at <= lastMiss { return .clearGuidance }
        if let lastMiss, fix.at.timeIntervalSince(lastMiss) > 4 { clearMisses() }
        firstMiss = firstMiss ?? fix.at
        lastMiss = fix.at
        misses += 1
        guard let firstMiss, misses >= 3, fix.at.timeIntervalSince(firstMiss) >= 3,
              nextRequest.map({ now >= $0 }) ?? true else { return .clearGuidance }
        nextRequest = now.addingTimeInterval(15)
        clearMisses()
        return .requestReroute
    }
    private mutating func clearMisses() { firstMiss = nil; lastMiss = nil; misses = 0 }
}

actor RidePlanner {
    private let provider: any RideRouting
    private var requestActive = false
    init(provider: any RideRouting) { self.provider = provider }
    func route(to destination: RideDestination, from fix: RideFix, now: Date) async throws -> RidePlan {
        guard !requestActive else { throw RidePlanningError.activeRequest }
        guard destination.coordinate.isValid, !destination.name.isEmpty else { throw RidePlanningError.invalidDestination }
        guard fix.isFresh(at: now) else { throw RidePlanningError.inadequateGPS }
        requestActive = true
        defer { requestActive = false }
        try Task.checkCancellation()
        let result = try await provider.route(from: fix.coordinate, to: destination.coordinate)
        try Task.checkCancellation()
        guard result.points.count >= 2, result.points.count <= 15_000,
              result.points.allSatisfy(\.isValid),
              result.distanceMeters.isFinite, result.distanceMeters >= 8 else { throw RidePlanningError.invalidResponse }
        return result
    }
}
