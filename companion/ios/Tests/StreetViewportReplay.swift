import Foundation
import CoreLocation

@main enum StreetViewportReplay {
    static func main() {
        func edge(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Street {
            .init(a: .init(x: ax, y: ay), b: .init(x: bx, y: by))
        }
        let road = (0..<35).map { i -> Street in
            let x = Double(i * 9) - 162
            return edge(x, -40, x+9, -40)
        }
        let fork = edge(0, -40, 0, -158)
        let sideRoad = edge(85, -360, 85, -130)
        let flyover = edge(-600,-170,600,-170)
        let out = StreetViewport.select(road + [fork, sideRoad, flyover, edge(-300,-600,300,-600)], course: 0)
        precondition(out.count == 6, "Collinear edges should merge on either side without flattening the real junction")
        precondition(out.contains { $0.a.x == 0 && $0.b.x == 0 && min($0.a.y,$0.b.y) == -158 })
        precondition(out.contains { $0.a.y == -170 && $0.b.y == -170 && abs($0.b.x-$0.a.x) > 750 })
        precondition(out.contains { $0.a.x == 85 && $0.b.x == 85 && min($0.a.y,$0.b.y) == -360 })
        precondition(out.contains { $0.a.y == -600 && $0.b.y == -600 })
        precondition(StreetViewport.select([edge(-320,-700,320,-700)], course: 0).isEmpty)
        let crowded = (0..<14).map { i in edge(-105, Double(i * 8)-105, 105, Double(i * 8)-105) }
        let remote = [edge(-310,-500,300,-500), edge(-320,210,320,210),
                      edge(-285,-300,-285,280), edge(300,-295,300,280)]
        let combined = StreetViewport.select(crowded + remote, course: 0)
        precondition(combined.count == 12)
        precondition(combined.filter { $0.a.x == -105 && $0.b.x == 105 }.count == 8)
        precondition(combined.filter { abs($0.a.x) > 280 }.count == 4)
        let boundary = StreetTile(z: 14, x: 13530, y: 6498)
        let nearEdge = boundary.point(x: 1000, y: 2048, extent: 4096)
        let covering = StreetTile.nearby(nearEdge, coverageMeters: StreetViewport.tileCoverageMeters)
        precondition(covering.contains(boundary))
        precondition(covering.contains(.init(z:14, x:13529, y:6498)))
        let seam = StreetTile.nearby(.init(latitude: 34, longitude: 180))
        precondition(seam.contains { $0.x == 0 } && seam.contains { $0.x == 16383 })
        let lat = 34.8, lon = 117.3
        let path = (0...100).map { i in CLLocationCoordinate2D(latitude: lat+Double(i)*9/111_195, longitude: lon) }
        var route = try! Route(path)
        let fix = CLLocation(coordinate: path[0], altitude: 0, horizontalAccuracy: 8, verticalAccuracy: -1,
                             course: 0, speed: 10, timestamp: Date())
        let slice = route.update(fix)!.points
        precondition(slice.count <= 18 && slice.last!.y < -840, "Long straight routes must cross the expanded viewport")
        let corner = StreetViewport.select([edge(5,0,5,-30), edge(5,-30,37,-31)], course: 90)
        precondition(corner.count == 2, "Heading-up must keep true bends separate")
        let many = (0..<50).map { i in edge(Double(i)-25,-160,Double(i)-25,160) }
        precondition(StreetViewport.select(many, course: 0).count <= 12)
        let frame = Snapshot(points: [.init(x:0,y:0),.init(x:0,y:-85)], turn: Turn.amap(11),
                             next: 85, remaining: 200, course: 0, speed: nil, progress: 5, streets: out)
        let bytes = Wire.packets(frame, seq: 9)
        precondition(Turn.amap(65) == .mapOnly && Turn.amap(8) == .mapOnly && Turn.amap(2) == .left)
        precondition(bytes[0][0] == 0x71 && bytes[0][3] == 4 && bytes.last == Data([0x73,9]))
        precondition(Wire.version(nil) == 1 && Wire.version(Data([2,0])) == 1 && Wire.version(Data([2])) == 2)
        print("Viewport, real branch geometry, crossing, limited payload, complex-turn frame and legacy capability passed")
    }
}
