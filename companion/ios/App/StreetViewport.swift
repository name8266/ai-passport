import Foundation

/// Keep actual geometry inside the receiver's widest view, give connected
/// approaches useful space in the packet, and never invent junctions.
enum StreetViewport {
    private struct Node: Hashable {
        let x: Int
        let y: Int
        init(_ p: Vec) { x = Int((p.x / 2).rounded()); y = Int((p.y / 2).rounded()) }
    }
    private struct Edge: Hashable {
        let a: Node
        let b: Node
        init(_ p: Street) {
            let x = Node(p.a), y = Node(p.b)
            let sorted = (x.x, x.y) < (y.x, y.y)
            a = sorted ? x : y
            b = sorted ? y : x
        }
    }
    static func select<S: Sequence>(_ input: S, course: Double) -> [Street] where S.Element == Street {
        guard course.isFinite else { return [] }
        let angle = course * .pi / 180
        let c = cos(angle), s = sin(angle)
        func rotate(_ p: Vec) -> Vec { .init(x: c*p.x + s*p.y, y: -s*p.x + c*p.y) }
        func north(_ p: Vec) -> Vec { .init(x: c*p.x - s*p.y, y: s*p.x + c*p.y) }
        var segments: [Street] = [], seen: Set<Edge> = []
        for entry in input {
            guard entry.a.x.isFinite, entry.a.y.isFinite, entry.b.x.isFinite, entry.b.y.isFinite,
                  let road = clipped(.init(a: rotate(entry.a), b: rotate(entry.b))),
                  (road.b - road.a).length >= 2, seen.insert(.init(road)).inserted else { continue }
            segments.append(road)
        }
        // Join only degree-two endpoints with near-identical geometry. A shared
        // junction or corner retains its original vertices and direction.
        var at: [Node:[Int]] = [:]
        for (i, r) in segments.enumerated() {
            at[Node(r.a), default: []].append(i)
            at[Node(r.b), default: []].append(i)
        }
        var used: Set<Int> = []
        func extend(_ start: Vec, _ initial: Vec, _ first: Int) -> Vec {
            var p = initial, i = first
            while let links = at[Node(p)], links.count == 2,
                  let j = links.first(where: { $0 != i && !used.contains($0) }) {
                let link = segments[j]
                let forward = (link.a-p).length < (link.b-p).length
                let join = forward ? link.a : link.b
                let target = forward ? link.b : link.a
                let a = p-start, b = target-p
                let angle = a.dot(b) / max(0.1, a.length * b.length)
                let chord = target-start
                let bend = abs(chord.x*a.y - chord.y*a.x) / max(0.1,chord.length)
                guard (join-p).length <= 1.2, angle >= 0.997, bend <= 1.2 else { break }
                used.insert(j)
                p = target; i = j
            }
            return p
        }
        typealias Candidate = (road: Street, score: Double, bin: Int)
        var near: [Candidate] = [], wide: [Candidate] = []
        for (i, road) in segments.enumerated() where used.insert(i).inserted {
            let b = extend(road.a, road.b, i)
            let a = extend(b, road.a, i)
            let full = Street(a: a, b: b)
            guard (b-a).length >= 5 else { continue }
            // Rank on the part actually visible at the normal zoom. A long
            // outer road clipping only a corner should not crowd out a junction.
            let inner = clipped(full, bounds: normal)
            let usable = inner.flatMap { ($0.b-$0.a).length >= 5 ? $0 : nil }
            let ranked = usable ?? full
            let v = ranked.b-ranked.a, length = v.length
            let focus = Vec(x: 0, y: -48)
            let close = ranked.a + v * min(1, max(0, (focus-ranked.a).dot(v)/v.dot(v)))
            let mid = (ranked.a+ranked.b)*0.5
            let bin = abs(v.x) >= abs(v.y) ? (mid.y < -50 ? 0 : 1) : (mid.x < 0 ? 2 : 3)
            let candidate = (Street(a: north(a), b: north(b)),
                             (close-focus).length-min(length,180)*0.25, bin)
            if usable != nil { near.append(candidate) } else { wide.append(candidate) }
        }
        func diverse(_ pool: [Candidate], perBin: Int) -> [Street] {
            var binCount = [0,0,0,0]
            var first: [Street] = [], fallback: [Street] = []
            for c in pool.sorted(by: { $0.score < $1.score }) {
                if binCount[c.bin] < perBin { first.append(c.road); binCount[c.bin] += 1 }
                else { fallback.append(c.road) }
            }
            return first + fallback
        }
        let local = diverse(near, perBin: 2)
        let outer = diverse(wide, perBin: 1)
        let cap = 12
        let reserve = min(4, outer.count)
        return Array((Array(local.prefix(cap - reserve)) + outer + local.dropFirst(cap - reserve)).prefix(cap))
    }
    private struct Bounds { let minX, maxX, minY, maxY: Double }
    // The 240 × 320 map is anchored at (120,201). Keep shared geometry
    // for widest 0.30 px/m and reserve distinct normal 0.80 px/m detail.
    private static let widest = Bounds(minX: -390, maxX: 387, minY: -660, maxY: 383)
    private static let normal = Bounds(minX: -146, maxX: 145, minY: -247, maxY: 143)
    // Also covers heading changes: the most distant corner is 767 m away.
    static let tileCoverageMeters = 790.0

    private static func clipped(_ road: Street, bounds: Bounds = widest) -> Street? {
        let d = road.b-road.a
        var low = 0.0, high = 1.0
        for (p,q) in [(-d.x, road.a.x-bounds.minX), (d.x, bounds.maxX-road.a.x),
                      (-d.y, road.a.y-bounds.minY), (d.y, bounds.maxY-road.a.y)] {
            if abs(p) < 0.0000001 {
                if q < 0 { return nil }
            } else if p < 0 { low = max(low,q/p) }
            else { high = min(high,q/p) }
            if low > high { return nil }
        }
        return .init(a: road.a+d*low, b: road.a+d*high)
    }
}
