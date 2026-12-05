import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Adapter for an explicitly configured HTTPS motorcycle router; no public demo default.
struct ValhallaMotorcycleRouter: RideRouting {
    private let endpoint: URL
    private let session: URLSession
    init?(endpoint: URL, session: URLSession = .shared) {
        guard endpoint.scheme?.lowercased() == "https", endpoint.host != nil,
              endpoint.user == nil, endpoint.password == nil,
              endpoint.query == nil, endpoint.fragment == nil,
              endpoint.lastPathComponent == "route" else { return nil }
        self.endpoint = endpoint
        self.session = session
    }
    enum NetworkError: LocalizedError {
        case badService, unsupportedTurn
        var errorDescription: String? {
            switch self {
            case .badService: return "摩托算路服务没有返回可用路线。"
            case .unsupportedTurn: return "这条路线包含当前副屏无法正确表达的复杂路口。"
            }
        }
    }
    private struct MotorcycleOptions: Encodable {
        let use_highways: Double = 0
    }
    private struct CostOptions: Encodable { let motorcycle = MotorcycleOptions() }
    private struct Request: Encodable {
        let locations: [RideCoordinate]
        let costing = "motorcycle"
        let costing_options = CostOptions()
        let units = "kilometers"
    }
    private struct Answer: Decodable {
        struct Trip: Decodable {
            struct Leg: Decodable {
                struct Maneuver: Decodable {
                    let type: Int
                    let begin_shape_index: Int
                }
                let shape: String
                let maneuvers: [Maneuver]
            }
            struct Summary: Decodable { let length: Double }
            let legs: [Leg]
            let status: Int
            let summary: Summary
        }
        let trip: Trip
    }
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    func route(from origin: RideCoordinate, to destination: RideCoordinate) async throws -> RidePlan {
        var request = URLRequest(url: endpoint, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Request(locations: [origin, destination]))
        let (data, response) = try await session.data(for: request, delegate: NoRedirects())
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw NetworkError.badService }
        return try Self.decode(data)
    }
    static func decode(_ data: Data) throws -> RidePlan {
        guard data.count <= 1_000_000 else { throw NetworkError.badService }
        let trip = try JSONDecoder().decode(Answer.self, from: data).trip
        guard trip.status == 0, trip.legs.count == 1, let leg = trip.legs.first,
              !leg.maneuvers.isEmpty, trip.summary.length.isFinite, trip.summary.length >= 0.008 else {
            throw NetworkError.badService
        }
        let points = try decodePolyline(leg.shape)
        var cues: [RideCue] = []
        var previous = 0
        for maneuver in leg.maneuvers {
            let index = maneuver.begin_shape_index
            guard index >= previous, points.indices.contains(index) else { throw NetworkError.badService }
            previous = index
            switch maneuver.type {
            case 1, 2, 3, 4, 5, 6, 7, 8: continue
            case 9, 10, 11: cues.append(.init(shapeIndex: index, kind: 2))
            case 14, 15, 16: cues.append(.init(shapeIndex: index, kind: 1))
            default: throw NetworkError.unsupportedTurn // Do not turn U-turns/roundabouts into a simple arrow.
            }
        }
        return .init(points: points, distanceMeters: trip.summary.length * 1000, cues: cues)
    }
    private static func decodePolyline(_ value: String) throws -> [RideCoordinate] {
        let bytes = Array(value.utf8)
        guard bytes.count <= 180_000 else { throw NetworkError.badService }
        var i = 0, lat = 0, lon = 0
        var points: [RideCoordinate] = []
        func readDelta() throws -> Int {
            var n = 0, shift = 0
            while i < bytes.count, shift < 30 {
                let b = Int(bytes[i]) - 63
                i += 1
                guard b >= 0, b <= 63 else { throw NetworkError.badService }
                n |= (b & 31) << shift
                if b < 32 { return n & 1 == 0 ? n >> 1 : ~(n >> 1) }
                shift += 5
            }
            throw NetworkError.badService
        }
        while i < bytes.count {
            guard points.count < 15_000 else { throw NetworkError.badService }
            lat += try readDelta()
            lon += try readDelta()
            let item = RideCoordinate(lat: Double(lat) / 1_000_000, lon: Double(lon) / 1_000_000)
            guard item.isValid else { throw NetworkError.badService }
            points.append(item)
        }
        guard points.count >= 2 else { throw NetworkError.badService }
        return points
    }
}
