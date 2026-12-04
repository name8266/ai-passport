import CoreLocation
import Foundation
import MapKit

struct Street {
    let a: Vec
    let b: Vec
}
struct RoadLayer {
    private let edges: [Street]

    init(data: Data, origin: CLLocationCoordinate2D) throws {
        guard data.count <= 8_000_000 else { throw RouteError.tooLarge }
        let features = try MKGeoJSONDecoder().decode(data)
        var output: [Street] = []
        for feature in features {
            let shape = (feature as? MKGeoJSONFeature)?.geometry ?? []
            for object in shape {
                let lines = (object as? MKPolyline).map { [$0] } ??
                            (object as? MKMultiPolyline)?.polylines ?? []
                for line in lines where line.pointCount >= 2 {
                    let raw = line.points()
                    for i in 1..<line.pointCount {
                        let a = Route.project(raw[i - 1].coordinate, from: origin)
                        let b = Route.project(raw[i].coordinate, from: origin)
                        if a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite, (b - a).length >= 3 {
                            output.append(.init(a: a, b: b))
                            if output.count > 15000 { throw RouteError.tooLarge }
                        }
                    }
                }
            }
        }
        guard !output.isEmpty else { throw RouteError.invalidGPX }
        edges = output
    }

    func near(_ current: Vec) -> [Street] {
        var closest: [(distance: Double, road: Street)] = []
        for edge in edges {
            let a = edge.a - current, b = edge.b - current
            let d = b - a
            let t = min(1, max(0, (a * -1).dot(d) / d.dot(d)))
            let gap = (a + d * t).length
            if gap >= 210 || closest.count == 12 && gap > closest.last!.distance { continue }
            if let at = closest.firstIndex(where: { gap < $0.distance }) {
                closest.insert((gap, .init(a: a, b: b)), at: at)
            } else {
                closest.append((gap, .init(a: a, b: b)))
            }
            if closest.count > 12 { closest.removeLast() }
        }
        return closest.map { $0.road }
    }
}
