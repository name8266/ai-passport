import Foundation
import CoreLocation

struct StreetTile: Hashable, Sendable {
    let z: Int, x: Int, y: Int
    static func nearby(_ p: CLLocationCoordinate2D) -> [Self] {
        let z = 14, size = 16_384.0
        let xf = (p.longitude + 180) / 360 * size
        let rad = max(-85, min(85, p.latitude)) * .pi / 180
        let yf = (1 - asinh(tan(rad)) / .pi) * 0.5 * size
        let x = min(16383, max(0, Int(xf))), y = min(16383, max(0, Int(yf)))
        let u = xf - Double(x), v = yf - Double(y)
        let xs = u < 0.17 && x > 0 ? [x,x-1] : u > 0.83 && x < 16383 ? [x,x+1] : [x]
        let ys = v < 0.17 && y > 0 ? [y,y-1] : v > 0.83 && y < 16383 ? [y,y+1] : [y]
        return xs.flatMap { col in ys.map { .init(z:z, x:col, y:$0) } }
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

actor OpenStreetTiles {
    private var endpoints: URL?
    private var tiles: [StreetTile: [StreetVectorTile.Road]] = [:]
    private var recent: [StreetTile] = []
    private let network = URLSession(configuration: .ephemeral)
    private struct Metadata: Decodable { let tiles: [String] }
    func load(_ keys: [StreetTile]) async throws -> [StreetVectorTile.Road] {
        var output: [StreetVectorTile.Road] = []
        for k in keys {
            try Task.checkCancellation()
            if let value = tiles[k] {
                recent.removeAll { $0 == k }; recent.append(k); output += value; continue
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
            let value = try StreetVectorTile.roads(data,tile:k)
            tiles[k] = value; recent.append(k)
            if recent.count > 12 { tiles.removeValue(forKey: recent.removeFirst()) }
            output += value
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
