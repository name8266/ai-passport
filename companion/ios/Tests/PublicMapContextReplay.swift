import Foundation
import CoreLocation

@main enum PublicMapContextReplay {
    static func main() throws {
        func integer(_ x: Int) -> [UInt8] {
            var v = UInt(x), output: [UInt8] = []
            while v > 127 { output.append(UInt8(v & 127) | 128); v >>= 7 }
            return output + [UInt8(v)]
        }
        func field(_ f: Int, bytes: [UInt8]) -> [UInt8] {
            integer(8*f+2) + integer(bytes.count) + bytes
        }
        func scalar(_ f: Int, _ v: Int) -> [UInt8] { integer(8*f) + integer(v) }
        func feature(_ type: Int, _ tags: [UInt8], _ geometry: [UInt8]) -> [UInt8] {
            field(2, bytes: tags) + scalar(3, type) + field(4, bytes: geometry)
        }
        func layer(_ name: String, _ features: [[UInt8]], _ keys: [String] = [], _ values: [String] = []) -> [UInt8] {
            var contents = field(1, bytes: Array(name.utf8))
            for f in features { contents += field(2, bytes: f) }
            for k in keys { contents += field(3, bytes: Array(k.utf8)) }
            for v in values { contents += field(4, bytes: field(1, bytes: Array(v.utf8))) }
            return field(3, bytes: contents + scalar(5, 4096) + scalar(15, 2))
        }
        // Clockwise exterior, inner counter-clockwise hole, and second separate exterior.
        let shape: [UInt8] = [9, 20, 20, 26, 80, 0, 0, 80, 79, 0, 15,
            9, 20, 59, 26, 0, 20, 20, 0, 0, 19, 15, 9, 120, 0, 26, 80, 0, 0, 80, 79, 0, 15]
        let tile = StreetTile(z:14, x:13530, y:6498)
        let polygon = feature(3, [], shape)
        let school = feature(1, [0,0,1,1], [9,20,40])
        let stop = feature(1, [0,2,1,3], [9,21,41])
        let bytes = layer("building", [polygon]) + layer("poi", [school, stop], ["class","name"], ["school","测试学校","bus","测试公交"])
        let context = try StreetVectorTile.context(Data(bytes), tile: tile)
        precondition(context.areas.map(\.rings.count) == [2,1], "Group hole with exterior and preserve distinct polygon")
        precondition(context.areas.allSatisfy { $0.kind == .building })
        precondition(context.landmarks.map(\.name) == ["测试学校"], "Verified Chinese value, no bus stop labels")
        try assertRejected(Data(layer("building", [feature(3, [], Array(shape.dropLast()))])), tile)
        guard CommandLine.arguments.count == 2 else { fatalError("Supply fixed public fixture PBF") }
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let publicTile = try StreetVectorTile.context(data, tile: tile)
        precondition(publicTile.areas.contains { $0.kind == .building })
        precondition(publicTile.areas.contains { $0.kind == .residential })
        precondition(publicTile.areas.contains { $0.kind == .water })
        precondition(publicTile.landmarks.contains { $0.kind == .water && $0.name == "匡山水库" })
        precondition(publicTile.landmarks.allSatisfy { CLLocationCoordinate2DIsValid($0.point) })
        let stats = Dictionary(grouping: publicTile.areas, by: \.kind).mapValues(\.count)
        let labels = Dictionary(grouping: publicTile.landmarks, by: \.kind).mapValues(\.count)
        print("Verified public tile contexts:", stats, labels, "MVT rings, holes, classifier and malformed geometry PASS")
    }
    private static func assertRejected(_ bytes: Data, _ tile: StreetTile) throws {
        do {
            _ = try StreetVectorTile.context(bytes, tile: tile)
            fatalError("Incomplete polygon did not fail closed")
        } catch {}
    }
}
