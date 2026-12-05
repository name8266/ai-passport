import Foundation
import CoreLocation

@main enum MapFeatureWireReplay {
    private static func labels() {
        func point(_ name: String?) -> MapFeature {
            .init(kind: .landmark, points: [.init(x: 12, y: -49)], name: name)
        }
        func pack(_ features: [MapFeature], version: UInt8 = 4) -> [[UInt8]] {
            let route = Snapshot(points: [.init(x: 0, y: 0), .init(x: 0, y: -100)],
                turn: .straight, next: 40, remaining: 100, course: 0, speed: 35,
                progress: 5, streets: [], mapFeatures: features)
            return Wire.packets(route, seq: 42, version: version).map(Array.init)
        }
        func restore(_ packets: [[UInt8]], index: UInt8) -> String? {
            let chunks = packets.filter { $0[0] == 0x77 && $0[2] == index }
            let lengths = chunks.map { $0.count - 4 }
            let feature = packets.first { $0[0] == 0x76 && $0[2] == index }
            guard !chunks.isEmpty else {
                precondition(feature?.count == 8)
                return nil
            }
            precondition(feature?.count == 9 && feature?[8] == UInt8(lengths.reduce(0,+)))
            precondition(chunks.enumerated().allSatisfy { i, c in
                c[1] == 42 && c[3] == UInt8(i * 16) && (5...20).contains(c.count)
            })
            precondition(chunks.firstIndex { $0[3] == 0 } != nil)
            return String(bytes: chunks.flatMap { $0.dropFirst(4) }, encoding: .utf8)
        }

        let bounded = pack([
            point("\u{200b}禁止隐藏"), point("混入\t制表"), point("断行\n测试"),
            point("\u{202e}方向"), point("内含\u{fe0f}变体"), point("独立 \u{0301}"),
            point("  社区中心学校公园  "), point("容量足够但前七项已经满了")
        ])
        // Invalid labels don't discard their legitimate map marker, and a marker
        // beyond the seven-feature budget never gets name frames.
        precondition(bounded.first?.last == 7)
        for i in UInt8(0)..<6 { precondition(restore(bounded,index:i) == nil) }
        precondition(restore(bounded,index:6) == "社区中心学校公园")
        precondition(bounded.allSatisfy { $0.count <= 20 } && bounded.last == [0x73,42])

        let decorated = String(repeating: "学", count: 6) + "e\u{0301}\u{0323}场馆中心"
        let capped = pack([point(decorated), point("  真名  "),point("第三个不会传名称")])
        precondition(restore(capped,index:0) == String(repeating:"学",count:6) + "…")
        precondition(restore(capped,index:1) == "真名" && restore(capped,index:2) == nil)
        precondition(capped.filter { $0[0] == 0x77 }.map { $0[3] } == [0,16,0])
        precondition(capped.allSatisfy { $0.count <= 20 })
        for (i, packet) in capped.enumerated() where packet[0] == 0x77 && packet[3] == 0 {
            precondition(capped[i-1][0] == 0x76 && capped[i-1][2] == packet[2])
        }
        let legacy = pack([point("保留图标")], version: 3)
        precondition(restore(legacy,index:0) == nil)
        for v in [1,2] as [UInt8] { precondition(!pack([point("忽略地图项")],version:v).contains { $0[0] == 0x76 || $0[0] == 0x77 }) }
        precondition(restore(pack([point(String(repeating:"x",count:300))]),index:0) == nil)
    }

    static func main() throws {
        func v(_ x: Double, _ y: Double) -> Vec { .init(x:x,y:y) }
        let home = LocalMapContext.Footprint(kind:.residential,
          rings:[[v(-140,-135),v(-35,-135),v(-35,-55),v(-140,-55),v(-140,-135)]])
        let hole = LocalMapContext.Footprint(kind:.water,
          rings:[[v(10,10),v(30,10),v(30,30),v(10,30)],[v(15,15),v(25,15),v(25,25)]])
        let park = LocalMapContext.Footprint(kind:.park,
          rings:[[v(-500,-525),v(30,-525),v(30,-380),v(-500,-380)]])
        let points: [LocalMapContext.Place] = [
            .init(kind:.school,name:"样例学校",point:v(-22,-102)),
            .init(kind:.school,name:"样例学校",point:v(-23,-102)),
            .init(kind:.district,name:"样例片区",point:v(40,-121)),
            .init(kind:.transit,name:"",point:v(0,0))
        ]
        let m = LocalMapContext.select(areas:[home,hole,park],places:points,course:0)
        precondition(m.features.filter { $0.kind == .residential }.count == 2)
        precondition(m.features.filter { $0.kind == .park }.count == 2)
        precondition(!m.features.contains { $0.kind == .water })
        precondition(m.named.count == 2 && m.features.count == 6)
        let snapshot = Snapshot(points:[v(0,0),v(0,-100)],turn:.mapOnly,next:40,remaining:100,
                                course:0,speed:35,progress:5,streets:[],mapFeatures:m.features)
        let v3 = Wire.packets(snapshot,seq:55,version:3)
        let v2 = Wire.packets(snapshot,seq:56,version:2)
        precondition(v3.first?.count == 14 && v3.first?.last == 6)
        precondition(v2.first?.count == 13 && !v2.contains { $0.first == 0x76 })
        precondition(v3.filter { $0.first == 0x76 }.count == 6 && v3.allSatisfy { $0.count <= 20 })
        precondition(Wire.version(Data([4])) == 4 && Wire.version(Data([3])) == 3 &&
                     Wire.version(Data([2])) == 2 && Wire.version(Data([5])) == 1 &&
                     Wire.version(Data([4,0])) == 1 && Wire.version(nil) == 1)
        let v4 = Wire.packets(snapshot, seq: 55, version: 4)
        precondition(v4.first == v3.first && v4.last == v3.last)
        precondition(v4.filter { $0.first == 0x77 }.count == 2)
        for packet in v4 where packet.first == 0x76 {
            if packet[2] < 4 { precondition(packet.count == 16) }
            else { precondition(packet.count == 9 && packet[8] == 12) }
        }
        precondition(v4.filter { $0.first == 0x77 }.map { String(decoding: $0.dropFirst(4), as: UTF8.self) } ==
                     m.named.map(\.name))
        labels()
        if CommandLine.arguments.count == 2 {
            let raw = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
            let map = try StreetVectorTile.context(raw,tile:.init(z:14,x:13530,y:6498))
            let center = CLLocationCoordinate2D(latitude:34.845,longitude:117.30)
            let areas = map.areas.map { a -> LocalMapContext.Footprint in
                let type: MapFeatureKind
                switch a.kind {
                case .building: type = .building
                case .residential: type = .residential
                case .park: type = .park
                case .water: type = .water
                }
                return .init(kind:type,rings:a.rings.map { $0.map { Route.project($0,from:center) } })
            }
            let places = map.landmarks.map {
                LocalMapContext.Place(kind:$0.kind == .school ? .school : .landmark,
                  name:$0.name,point:Route.project($0.point,from:center))
            }
            let results = [0.0,45,90,180,270].map{ LocalMapContext.select(areas:areas,places:places,course:$0) }
            precondition(results.contains { $0.features.contains { $0.kind.isArea } })
            precondition(results.contains { !$0.named.isEmpty })
            print("Public tile produced real visible fills and named landmarks without personal location")
        }
        print("Map feature clip, complete triangulation, hole omission, labels, BLE 20-byte and v2/v3 compatibility PASS")
    }
}
