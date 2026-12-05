import Foundation
import CoreLocation

struct StreetTile: Hashable, Sendable {
    let z: Int, x: Int, y: Int
    static func nearby(_ p: CLLocationCoordinate2D, coverageMeters: Double = 790) -> [Self] {
        guard CLLocationCoordinate2DIsValid(p), coverageMeters.isFinite, coverageMeters >= 0 else { return [] }
        let z = 14, size = 1 << 14
        let xf = (p.longitude + 180) / 360 * Double(size)
        let rad = max(-85, min(85, p.latitude)) * .pi / 180
        let yf = (1 - asinh(tan(rad)) / .pi) * 0.5 * Double(size)
        let col = Int(xf), row = min(size - 1, max(0, Int(yf)))
        // Ground metres per projected tile depend on latitude. Keep requested
        // coverage local and cap at one surrounding tile in each direction.
        let ground = 40_075_017 * cos(rad) / Double(size)
        let margin = min(0.98, coverageMeters / ground)
        func adjacent(_ cell: Int, _ fraction: Double) -> [Int] {
            [cell] + (fraction <= margin ? [cell-1] : []) +
                (1 - fraction <= margin ? [cell+1] : [])
        }
        func wrap(_ x: Int) -> Int { (x + size) % size }
        let xs = adjacent(col, xf-Double(col)).map(wrap)
        let ys = adjacent(row, yf-Double(row)).filter { (0..<size).contains($0) }
        // The current tile must be fetched first; crossing the antimeridian
        // wraps longitude without ever constructing an invalid tile.
        return xs.flatMap { x in ys.map { .init(z: z, x: x, y: $0) } }
    }
    func point(x sx: Int, y sy: Int, extent: Int) -> CLLocationCoordinate2D {
        let world = Double(1 << z)
        let a = (Double(x) + Double(sx)/Double(extent))/world
        let b = (Double(y) + Double(sy)/Double(extent))/world
        return .init(latitude: atan(sinh(.pi*(1-2*b))) * 180 / .pi, longitude: a*360-180)
    }
}

private struct VectorReader {
    let data: [UInt8]
    var i = 0
    enum ParseError: Error { case bounds }
    mutating func integer() throws -> UInt32 {
        var value: UInt32 = 0
        for shift in stride(from: 0, to: 35, by: 7) {
            guard i < data.count else { throw ParseError.bounds }
            let b = data[i]; i += 1
            guard shift != 28 || b <= 15 else { throw ParseError.bounds }
            value |= UInt32(b & 127) << shift
            if b < 128 { return value }
        }
        throw ParseError.bounds
    }
    mutating func varint64Skip() throws {
        for _ in 0..<10 {
            guard i < data.count else { throw ParseError.bounds }
            let b = data[i]; i += 1
            if b < 128 { return }
        }
        throw ParseError.bounds
    }
    mutating func field() throws -> (UInt32, UInt32) {
        let key = try integer()
        guard key >= 8 else { throw ParseError.bounds }
        return (key >> 3, key & 7)
    }
    mutating func bytes() throws -> [UInt8] {
        let n = Int(try integer())
        guard n <= data.count-i else { throw ParseError.bounds }
        defer { i += n }
        return Array(data[i..<(i+n)])
    }
    mutating func skip(_ wire: UInt32) throws {
        switch wire {
        case 0: try varint64Skip()
        case 1: guard data.count-i >= 8 else { throw ParseError.bounds }; i += 8
        case 2:
            let n = Int(try integer())
            guard data.count-i >= n else { throw ParseError.bounds }; i += n
        case 5: guard data.count-i >= 4 else { throw ParseError.bounds }; i += 4
        default: throw ParseError.bounds
        }
    }
}

enum StreetVectorTile {
    struct Road {
        let a: CLLocationCoordinate2D
        let b: CLLocationCoordinate2D
    }
    static func roads(_ bytes: Data, tile: StreetTile) throws -> [Road] {
        guard bytes.count <= 1_500_000 else { throw VectorReader.ParseError.bounds }
        var top = VectorReader(data: Array(bytes))
        var roads: [Road] = []
        while top.i < top.data.count {
            let (f,w) = try top.field()
            if f != 3 || w != 2 { try top.skip(w); continue }
            var layer = VectorReader(data: try top.bytes())
            var name = "", extent = 4096, features: [[UInt8]] = []
            var keys: [String] = [], values: [String] = []
            while layer.i < layer.data.count {
                let (f,w) = try layer.field()
                if f == 1 && w == 2 { name = String(decoding: try layer.bytes(), as: UTF8.self) }
                else if f == 5 && w == 0 { extent = Int(try layer.integer()) }
                else if f == 3 && w == 2 { keys.append(String(decoding: try layer.bytes(), as: UTF8.self)) }
                else if f == 4 && w == 2 {
                    var value = VectorReader(data: try layer.bytes()), string = ""
                    while value.i < value.data.count {
                        let (tag, wire) = try value.field()
                        if tag == 1 && wire == 2 { string = String(decoding: try value.bytes(), as: UTF8.self) }
                        else { try value.skip(wire) }
                    }
                    values.append(string)
                }
                else if f == 2 && w == 2 {
                    if features.count >= 10_000 { throw VectorReader.ParseError.bounds }
                    features.append(try layer.bytes())
                } else { try layer.skip(w) }
            }
            if name != "transportation" || !(256...16384).contains(extent) { continue }
            for feature in features {
                var fr = VectorReader(data: feature), geom: [UInt8] = [], tags: [UInt8] = []
                var type: UInt32 = 0
                while fr.i < fr.data.count {
                    let (f,w) = try fr.field()
                    if f == 2 && w == 2 { tags = try fr.bytes() }
                    else if f == 3 && w == 0 { type = try fr.integer() }
                    else if f == 4 && w == 2 { geom = try fr.bytes() } else { try fr.skip(w) }
                }
                if type != 2 { continue }
                let permitted: Set<String> = ["motorway", "trunk", "primary", "secondary", "tertiary", "minor", "service", "track"]
                var tagsReader = VectorReader(data: tags), roadClass = ""
                while tagsReader.i < tagsReader.data.count {
                    let k = Int(try tagsReader.integer()), v = Int(try tagsReader.integer())
                    if keys.indices.contains(k), values.indices.contains(v), keys[k] == "class" { roadClass = values[v] }
                }
                guard permitted.contains(roadClass) else { continue }
                var gr = VectorReader(data: geom), x = 0, y = 0
                var last: CLLocationCoordinate2D?
                func zig(_ v: UInt32) -> Int { Int(v >> 1) ^ (v & 1 == 1 ? -1 : 0) }
                while gr.i < gr.data.count {
                    let c = try gr.integer(), op = c & 7, count = Int(c >> 3)
                    guard (op == 1 || op == 2), (1...10000).contains(count) else { throw VectorReader.ParseError.bounds }
                    for _ in 0..<count {
                        x += zig(try gr.integer()); y += zig(try gr.integer())
                        guard abs(x) <= 4*extent, abs(y) <= 4*extent else { throw VectorReader.ParseError.bounds }
                        let p = tile.point(x: x, y: y, extent: extent)
                        if op == 2, let last {
                            roads.append(.init(a: last,b: p))
                            if roads.count >= 12000 { return roads }
                        }
                        last = p
                    }
                }
            }
        }
        return roads
    }
}

extension StreetVectorTile {
    enum AreaKind { case building, residential, park, water }
    enum LandmarkKind { case settlement, school, civic, attraction, water, peak }
    struct Area {
        let kind: AreaKind
        // Exterior followed by its holes, with no duplicate closing point.
        let rings: [[CLLocationCoordinate2D]]
    }
    struct Landmark {
        let kind: LandmarkKind
        let name: String
        let point: CLLocationCoordinate2D
    }
    struct Context {
        var areas: [Area] = []
        var landmarks: [Landmark] = []
    }
    struct MapSlice {
        var roads: [Road] = []
        var context = Context()
        mutating func append(_ other: MapSlice) {
            roads += other.roads
            context.areas += other.context.areas
            context.landmarks += other.context.landmarks
        }
    }
    private struct ContextPoint {
        let x: Int
        let y: Int
    }

    static func context(_ bytes: Data, tile: StreetTile) throws -> Context {
        guard bytes.count <= 1_500_000 else { throw VectorReader.ParseError.bounds }
        let included: Set<String> = ["building","landuse","park","water","place","poi","water_name","mountain_peak"]
        let names = ["name:zh-Hans","name:zh","name","name:nonlatin","name_en","name:en"]
        let relevant = Set(names + ["class"])
        var top = VectorReader(data: Array(bytes)), output = Context(), vertices = 0
        while top.i < top.data.count {
            let (f,w) = try top.field()
            guard (f,w) == (3,2) else { try top.skip(w); continue }
            let raw = try top.bytes()
            var lookup = VectorReader(data: raw), name = ""
            while lookup.i < lookup.data.count {
                let (f,w) = try lookup.field()
                if (f,w) == (1,2) { name = String(decoding: try lookup.bytes(), as: UTF8.self); break }
                try lookup.skip(w)
            }
            guard included.contains(name) else { continue }
            var layer = VectorReader(data: raw), extent = 4096, features: [[UInt8]] = []
            var keys: [String] = [], values: [String?] = []
            while layer.i < layer.data.count {
                let (f,w) = try layer.field()
                switch (f,w) {
                case (2,2):
                    guard features.count < 10_000 else { throw VectorReader.ParseError.bounds }
                    features.append(try layer.bytes())
                case (3,2):
                    guard keys.count < 4096 else { throw VectorReader.ParseError.bounds }
                    keys.append(String(decoding: try layer.bytes(), as: UTF8.self))
                case (4,2):
                    guard values.count < 16_384 else { throw VectorReader.ParseError.bounds }
                    var value = VectorReader(data: try layer.bytes()), string: String?
                    while value.i < value.data.count {
                        let (f,w) = try value.field()
                        if (f,w) == (1,2) { string = String(bytes: try value.bytes(), encoding: .utf8) }
                        else { try value.skip(w) }
                    }
                    values.append(string)
                case (5,0): extent = Int(try layer.integer())
                default: try layer.skip(w)
                }
            }
            guard (256...16384).contains(extent) else { continue }
            for feature in features {
                var reader = VectorReader(data: feature), geom: [UInt8] = [], tags = VectorReader(data: [])
                var type: UInt32 = 0
                while reader.i < reader.data.count {
                    let (f,w) = try reader.field()
                    switch (f,w) {
                    case (2,2): tags = VectorReader(data: try reader.bytes())
                    case (3,0): type = try reader.integer()
                    case (4,2): geom = try reader.bytes()
                    default: try reader.skip(w)
                    }
                }
                guard !geom.isEmpty, type == 1 || type == 3 else { continue }
                var attributes: [String:String] = [:]
                while tags.i < tags.data.count {
                    let k = Int(try tags.integer()), v = Int(try tags.integer())
                    guard keys.indices.contains(k), values.indices.contains(v) else { throw VectorReader.ParseError.bounds }
                    if relevant.contains(keys[k]), let value = values[v] { attributes[keys[k]] = value }
                }
                let category = attributes["class"] ?? ""
                if type == 3, let kind = areaKind(layer: name, category: category) {
                    guard output.areas.count < 1024, vertices < 32768 else { continue }
                    for group in try footprint(geom, extent: extent) {
                        let count = group.reduce(0) { $0 + $1.count }
                        if output.areas.count >= 1024 || vertices + count > 32768 { break }
                        output.areas.append(.init(kind: kind, rings: group.map { ring in
                            ring.map { tile.point(x: $0.x, y: $0.y, extent: extent) }
                        }))
                        vertices += count
                    }
                } else if type == 1, output.landmarks.count < 256,
                          let kind = landmarkKind(layer: name, category: category),
                          let label = featureName(names.lazy.compactMap({ attributes[$0] })) {
                    var gr = VectorReader(data: geom)
                    guard try gr.integer() == 9 else { continue } // A single actual point, not an inferred centroid.
                    var x = 0, y = 0
                    let point = try readPoint(&gr, x: &x, y: &y, extent: extent)
                    guard gr.i == gr.data.count else { continue }
                    output.landmarks.append(.init(kind: kind, name: label, point: tile.point(x: point.x, y: point.y, extent: extent)))
                }
            }
        }
        return output
    }
    private static func areaKind(layer: String, category: String) -> AreaKind? {
        switch layer {
        case "building": return .building
        case "landuse" where category == "residential": return .residential
        case "park": return .park
        case "water": return .water
        default: return nil
        }
    }
    private static func landmarkKind(layer: String, category: String) -> LandmarkKind? {
        switch layer {
        case "place": return .settlement
        case "mountain_peak": return .peak
        case "water_name": return .water
        case "poi":
            switch category {
            case "school","college","university": return .school
            case "hospital","town_hall","library","police","station": return .civic
            case "park","museum","attraction","stadium","sports_centre","monument","castle","zoo": return .attraction
            default: return nil // Do not flood the display with duplicate bus stops and generic businesses.
            }
        default: return nil
        }
    }
    private static func featureName<T: Sequence>(_ values: T) -> String? where T.Element == String {
        for raw in values where raw.utf8.count <= 256 {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, name.count <= 48,
               name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) { return name }
        }
        return nil
    }
    private static func readPoint(_ reader: inout VectorReader, x: inout Int, y: inout Int,
                                  extent: Int) throws -> ContextPoint {
        func zig(_ value: UInt32) -> Int { Int(value >> 1) ^ (value & 1 == 1 ? -1 : 0) }
        x += zig(try reader.integer()); y += zig(try reader.integer())
        guard abs(x) <= 4*extent, abs(y) <= 4*extent else { throw VectorReader.ParseError.bounds }
        return .init(x: x, y: y)
    }
    private static func footprint(_ geom: [UInt8], extent: Int) throws -> [[[ContextPoint]]] {
        var reader = VectorReader(data: geom), x = 0, y = 0, points = 0
        var groups: [[[ContextPoint]]] = []
        while reader.i < reader.data.count {
            guard try reader.integer() == 9 else { throw VectorReader.ParseError.bounds }
            var ring = [try readPoint(&reader, x: &x, y: &y, extent: extent)]
            let command = try reader.integer(), count = Int(command >> 3)
            guard command & 7 == 2 && count >= 2 else { throw VectorReader.ParseError.bounds }
            // Omit an oversized feature rather than showing a distorted/open polygon.
            guard count <= 1023, points + 1 + count <= 4096 else { return [] }
            for _ in 0..<count { ring.append(try readPoint(&reader, x: &x, y: &y, extent: extent)) }
            guard try reader.integer() == 15 else { throw VectorReader.ParseError.bounds }
            points += ring.count
            var winding: Int64 = 0
            for i in ring.indices {
                let p = ring[i], q = ring[(i+1)%ring.count]
                winding += Int64(p.x) * Int64(q.y) - Int64(q.x) * Int64(p.y)
            }
            if winding > 0 { groups.append([ring]) }
            else if winding < 0 && !groups.isEmpty { groups[groups.count-1].append(ring) }
        }
        return groups
    }
}

actor OpenStreetTiles {
    private var endpoints: URL?
    private var tiles: [StreetTile: StreetVectorTile.MapSlice] = [:]
    private var recent: [StreetTile] = []
    private let network = URLSession(configuration: .ephemeral)
    private struct Metadata: Decodable { let tiles: [String] }
    func load(_ keys: [StreetTile]) async throws -> [StreetVectorTile.Road] {
        try await loadMap(keys).roads
    }
    func loadMap(_ keys: [StreetTile]) async throws -> StreetVectorTile.MapSlice {
        var output = StreetVectorTile.MapSlice()
        for k in keys {
            try Task.checkCancellation()
            if let value = tiles[k] {
                recent.removeAll { $0 == k }; recent.append(k); output.append(value); continue
            }
            let base: URL
            if let endpoints { base = endpoints }
            else {
                let data = try await fetch(URL(string: "https://tiles.openfreemap.org/planet")!)
                guard let template = try JSONDecoder().decode(Metadata.self, from: data).tiles.first,
                      template.hasPrefix("https://tiles.openfreemap.org/planet/"),
                      template.hasSuffix("/{z}/{x}/{y}.pbf"),
                      let root = URL(string: String(template.dropLast("/{z}/{x}/{y}.pbf".count))),
                      root.host == "tiles.openfreemap.org" else { throw URLError(.badServerResponse) }
                endpoints = root; base = root
            }
            let url = base.appendingPathComponent(String(k.z)).appendingPathComponent(String(k.x)).appendingPathComponent("\(k.y).pbf")
            guard let data = try? await fetch(url) else { continue }
            let roads = try StreetVectorTile.roads(data,tile:k)
            // Optional context failing must not take down existing road geometry.
            let context = (try? StreetVectorTile.context(data, tile: k)) ?? .init()
            let value = StreetVectorTile.MapSlice(roads: roads, context: context)
            tiles[k] = value; recent.append(k)
            if recent.count > 12 { tiles.removeValue(forKey: recent.removeFirst()) }
            output.append(value)
        }
        return output
    }
    private func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url:url,timeoutInterval:8)
        request.setValue("ViceGrid iOS map preview",forHTTPHeaderField:"User-Agent")
        let (data, response) = try await network.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == "tiles.openfreemap.org",
              data.count <= 1_500_000 else { throw URLError(.badServerResponse) }
        return data
    }
}
