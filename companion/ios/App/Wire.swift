import Foundation

enum Wire {
    static let service = "FE506E00-495C-4645-BBDB-AAA7F7E530A1"
    static let write = "FE506E01-495C-4645-BBDB-AAA7F7E530A1"
    static let capability = "FE506E02-495C-4645-BBDB-AAA7F7E530A1"
    static func version(_ value: Data?) -> UInt8 {
        guard let value, value.count == 1, let version = value.first, (2...4).contains(version) else { return 1 }
        return version
    }
    private static func bytes(_ x: Int) -> [UInt8] {
        let n = UInt16(truncatingIfNeeded: x)
        return [UInt8(truncatingIfNeeded: n), UInt8(n >> 8)]
    }
    static func packets(_ frame: Snapshot, seq: UInt8, version: UInt8 = 2) -> [Data] {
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
        var map: [(feature: [UInt8], label: [UInt8])] = []
        if (3...4).contains(version) {
            var labels = 0
            for candidate in frame.mapFeatures {
                guard var feature = encodeFeature(candidate) else { continue }
                var label: [UInt8] = []
                if version == 4, labels < 2, !candidate.kind.isArea,
                   let name = candidate.name, let encoded = encodeName(name) {
                    label = encoded
                    feature.append(UInt8(encoded.count))
                    labels += 1
                }
                map.append((feature, label))
                if map.count == 7 { break }
            }
        }
        if !map.isEmpty { begin.append(UInt8(map.count)) }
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
        for (index, item) in map.enumerated() {
            let featureIndex = UInt8(index)
            list.append(Data([0x76, seq, featureIndex] + item.feature))
            for offset in stride(from: 0, to: item.label.count, by: 16) {
                let limit = min(offset + 16, item.label.count)
                list.append(Data([0x77, seq, featureIndex, UInt8(offset)] + item.label[offset..<limit]))
            }
        }
        list.append(Data([0x73, seq]))
        return list
    }
    private static func encodeName(_ raw: String) -> [UInt8]? {
        // A normal OpenMap name is short. Bound work even if a tile supplies a
        // single maliciously long grapheme; the limit is on bytes, not characters.
        guard raw.utf8.prefix(257).count <= 256 else { return nil }
        guard raw.unicodeScalars.allSatisfy({ scalar in
            if scalar.properties.isDefaultIgnorableCodePoint { return false }
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned,
                 .lineSeparator, .paragraphSeparator:
                return false
            default: return true
            }
        }) else { return nil }
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        // A free-standing combining mark has no visible base. Marks attached
        // to ordinary visible letters remain part of that original grapheme.
        guard name.allSatisfy({ character in
            var hasMark = false, hasVisibleBase = false
            for scalar in character.unicodeScalars {
                switch scalar.properties.generalCategory {
                case .nonspacingMark, .spacingMark, .enclosingMark: hasMark = true
                case .spaceSeparator: break
                default: hasVisibleBase = true
                }
            }
            return !hasMark || hasVisibleBase
        }) else { return nil }

        let budget = 24
        if name.utf8.count <= budget { return Array(name.utf8) }
        let ellipsis = Array("…".utf8)
        var prefix: [UInt8] = []
        for character in name {
            let bytes = String(character).utf8
            guard prefix.count + bytes.count + ellipsis.count <= budget else { break }
            prefix += bytes
        }
        guard !prefix.isEmpty else { return nil }
        return prefix + ellipsis
    }
    private static func encodeFeature(_ feature: MapFeature) -> [UInt8]? {
        guard feature.points.count == (feature.kind.isArea ? 3 : 1),
              feature.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite &&
                 abs($0.x) <= 1200 && abs($0.y) <= 1200 }) else { return nil }
        let pts = feature.points.map { (Int($0.x.rounded()),Int($0.y.rounded())) }
        if feature.kind.isArea {
            let a=pts[0], b=pts[1], c=pts[2]
            guard (b.0-a.0)*(c.1-a.1) != (b.1-a.1)*(c.0-a.0) else { return nil }
        }
        return [feature.kind.rawValue] + pts.flatMap { bytes($0.0) + bytes($0.1) }
    }
    static func clear(_ seq: UInt8) -> Data { Data([0x74, seq]) }
}
