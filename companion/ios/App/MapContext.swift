import Foundation

enum MapFeatureKind: UInt8 {
    case building, residential, park, water, school, medical, transit, landmark, district

    var isArea: Bool { rawValue < 4 }
    var caption: String {
        switch self {
        case .building: return "建筑"
        case .residential: return "住宅区"
        case .park: return "公园"
        case .water: return "水域"
        case .school: return "学校"
        case .medical: return "医疗"
        case .transit: return "车站"
        case .landmark: return "地标"
        case .district: return "片区"
        }
    }
}

struct MapFeature {
    let kind: MapFeatureKind
    // Exactly three actual boundary points for an area triangle, one for a point.
    let points: [Vec]
    let name: String?

    init(kind: MapFeatureKind, points: [Vec], name: String? = nil) {
        self.kind = kind
        self.points = points
        self.name = name
    }
}

enum LocalMapContext {
    struct Footprint {
        let kind: MapFeatureKind
        let rings: [[Vec]]
    }
    struct Place {
        let kind: MapFeatureKind
        let name: String
        let point: Vec
    }

    static func select(areas: [Footprint], places: [Place], course: Double) -> (features: [MapFeature], named: [Place]) {
        let heading = course * .pi / 180
        let c = cos(heading), s = sin(heading)
        func headingUp(_ p: Vec) -> Vec { .init(x:c*p.x+s*p.y,y:-s*p.x+c*p.y) }
        func northUp(_ p: Vec) -> Vec { .init(x:c*p.x-s*p.y,y:s*p.x+c*p.y) }
        var fills: [(kind: MapFeatureKind, triangles: [MapFeature], score: Double, center: Vec)] = []
        for polygon in areas where polygon.kind.isArea && polygon.rings.count == 1 {
            let raw = polygon.rings[0]
            guard raw.count >= 3, raw.count <= 96,
                  raw.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) < 40_000 && abs($0.y) < 40_000 }) else { continue }
            let onscreen = clip(raw.map(headingUp))
            let coarse = simplify(onscreen, tolerance: polygon.kind == .building ? 1.5 : 6)
            guard let triangles = tessellate(coarse), !triangles.isEmpty, triangles.count <= 4 else { continue }
            let center = coarse.reduce(Vec(x:0,y:0),+) * (1.0/Double(coarse.count))
            let distance = (center - Vec(x:0,y:-75)).length
            let area = abs(twiceArea(coarse))*0.5
            guard area >= 12 else { continue }
            fills.append((polygon.kind, triangles.map {
                .init(kind: polygon.kind, points: $0.map(northUp))
            }, distance - min(180, sqrt(area))*0.7 + (polygon.kind == .building ? 35 : 0), center))
        }
        fills.sort { $0.score < $1.score }
        var selected: [MapFeature] = [], used: [MapFeatureKind: [Vec]] = [:]
        // One nearby region of each category before extra patches. Do not partially
        // fill a shape: a triangle omitted from a polygon would invent a boundary.
        for preferred in [true,false] {
            for f in fills {
                let centers = used[f.kind] ?? []
                guard (!preferred || centers.isEmpty),
                      !centers.contains(where: { ($0-f.center).length<9 }),
                      f.triangles.count + selected.count <= 4 else { continue }
                selected += f.triangles
                used[f.kind,default:[]].append(f.center)
            }
        }

        let placesNear = places.compactMap { p -> (place: Place, q: Vec, score: Double)? in
            let q = headingUp(p.point)
            guard !p.kind.isArea, !p.name.isEmpty, q.x.isFinite, q.y.isFinite,
                  abs(q.x) <= 360, (-620...350).contains(q.y) else { return nil }
            return (p,q,(q-Vec(x:0,y:-50)).length + (p.kind == .district ? 28 : p.kind == .landmark ? 18 : 0))
        }.sorted { $0.score < $1.score }
        var named: [Place] = [], anchors: [Vec] = []
        for p in placesNear {
            if named.contains(where: { $0.name == p.place.name }) ||
                anchors.contains(where: { ($0-p.q).length < 45 }) { continue }
            anchors.append(p.q)
            named.append(p.place)
            selected.append(.init(kind: p.place.kind, points: [p.place.point], name: p.place.name))
            if named.count == 3 { break }
        }
        return (selected,named)
    }

    private static func clip(_ raw: [Vec]) -> [Vec] {
        var points = raw
        // Matches Passport zoom 1; firmware clips the same geometry at tighter zoom.
        for (axis, limit, sign) in [(0,-385.0,1.0),(0,383.0,-1.0),(1,-650.0,1.0),(1,373.0,-1.0)] {
            func d(_ p: Vec) -> Double { ((axis == 0 ? p.x : p.y) - limit)*sign }
            guard var p = points.last else { return [] }
            var next: [Vec] = []
            for q in points {
                let a = d(p), b = d(q)
                if (a >= 0) != (b >= 0) { next.append(p+(q-p)*(a/(a-b))) }
                if b >= 0 { next.append(q) }
                p = q
            }
            points = next
        }
        return points
    }

    private static func cross(_ a: Vec, _ b: Vec) -> Double { a.x*b.y-a.y*b.x }
    private static func twiceArea(_ ring: [Vec]) -> Double {
        guard ring.count >= 3 else { return 0 }
        return ring.indices.reduce(0) { $0 + cross(ring[$1],ring[($1+1)%ring.count]) }
    }
    private static func simplify(_ input: [Vec], tolerance: Double) -> [Vec] {
        var ring: [Vec] = []
        for p in input where ring.last.map({ ($0-p).length>0.6 }) ?? true { ring.append(p) }
        if ring.count > 1 && (ring[0]-ring[ring.count-1]).length<0.6 { ring.removeLast() }
        while ring.count > 3 {
            var candidate: (Int,Double)?
            for i in ring.indices {
                let a=ring[(i+ring.count-1)%ring.count], b=ring[i], c=ring[(i+1)%ring.count]
                let chord=c-a
                guard chord.length >= 1 else { continue }
                let t=(b-a).dot(chord)/chord.dot(chord)
                guard (0...1).contains(t) else { continue }
                let error=abs(cross(chord,b-a))/chord.length
                if error <= tolerance && (candidate.map { error<$0.1 } ?? true) { candidate=(i,error) }
            }
            guard let candidate else { break }
            ring.remove(at:candidate.0)
        }
        return ring
    }
    private static func tessellate(_ ring: [Vec]) -> [[Vec]]? {
        guard (3...6).contains(ring.count) else { return nil }
        var idx = Array(ring.indices)
        var result: [[Vec]] = []
        let sign = twiceArea(ring)>0 ? 1.0 : -1.0
        while idx.count > 2 {
            var chosen: Int?
            for i in idx.indices {
                let a=idx[(i+idx.count-1)%idx.count], b=idx[i], c=idx[(i+1)%idx.count]
                let triangle=[ring[a],ring[b],ring[c]]
                guard sign*cross(ring[b]-ring[a],ring[c]-ring[a]) > 3 else { continue }
                let containsOther = idx.contains { j in
                    guard j != a && j != b && j != c else { return false }
                    return sign*cross(ring[b]-ring[a],ring[j]-ring[a]) >= 0 &&
                           sign*cross(ring[c]-ring[b],ring[j]-ring[b]) >= 0 &&
                           sign*cross(ring[a]-ring[c],ring[j]-ring[c]) >= 0
                }
                if !containsOther { chosen=i; result.append(triangle); break }
            }
            guard let chosen else { return nil }
            idx.remove(at:chosen)
        }
        return result
    }
}
