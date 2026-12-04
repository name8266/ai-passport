import Foundation

enum Wire {
    static let service = "FE506E00-495C-4645-BBDB-AAA7F7E530A1"
    static let write = "FE506E01-495C-4645-BBDB-AAA7F7E530A1"
    private static func bytes(_ x: Int) -> [UInt8] {
        let n = UInt16(truncatingIfNeeded: x)
        return [UInt8(truncatingIfNeeded: n), UInt8(n >> 8)]
    }
    static func packets(_ frame: Snapshot, seq: UInt8) -> [Data] {
        let points = Array(frame.points.prefix(18))
        guard points.count >= 2 else { return [clear(seq)] }
        var begin: [UInt8] = [0x71, seq, UInt8(points.count), frame.turn.rawValue]
        begin += bytes(Int(min(65535, max(0, frame.next)).rounded()))
        begin += bytes(Int(min(65535, max(0, frame.remaining)).rounded()))
        begin += bytes(Int(frame.course.rounded()) % 360)
        begin.append(frame.speed.map { UInt8(min(254, max(0, $0)).rounded()) } ?? 255)
        begin.append(UInt8(min(100, max(0, frame.progress)).rounded()))
        let streets = Array(frame.streets.prefix(12))
        begin.append(UInt8(streets.count))
        var list = [Data(begin)]
        for from in stride(from: 0, to: points.count, by: 4) {
            let count = min(4, points.count - from)
            var pkt: [UInt8] = [0x72, seq, UInt8(from), UInt8(count)]
            for p in points[from..<(from + count)] {
                pkt += bytes(Int(min(1200, max(-1200, p.x)).rounded()))
                pkt += bytes(Int(min(1200, max(-1200, p.y)).rounded()))
            }
            list.append(Data(pkt))
        }
        for from in stride(from: 0, to: streets.count, by: 2) {
            let count = min(2, streets.count - from)
            var pkt: [UInt8] = [0x75, seq, UInt8(from), UInt8(count)]
            for road in streets[from..<(from + count)] {
                for p in [road.a, road.b] {
                    pkt += bytes(Int(min(1200, max(-1200, p.x)).rounded()))
                    pkt += bytes(Int(min(1200, max(-1200, p.y)).rounded()))
                }
            }
            list.append(Data(pkt))
        }
        list.append(Data([0x73, seq]))
        return list
    }
    static func clear(_ seq: UInt8) -> Data { Data([0x74, seq]) }
}
