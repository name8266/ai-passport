import CoreLocation
import Foundation

@main struct OpenStreetTileFixture {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("Run with the public test tile 14/13530/6498.pbf") }
        let publicCenter = CLLocationCoordinate2D(latitude: 34.845, longitude: 117.30)
        let tile = StreetTile(z: 14, x: 13530, y: 6498)
        precondition(StreetTile.nearby(publicCenter).contains(tile))
        let raw = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let roads = try StreetVectorTile.roads(raw,tile:tile)
        precondition(roads.count > 25)
        precondition(roads.allSatisfy {
            CLLocationCoordinate2DIsValid($0.a) && CLLocationCoordinate2DIsValid($0.b)
        })
        var malformed = raw
        malformed.append(Data([0xff]))
        do {
            _ = try StreetVectorTile.roads(malformed,tile:tile)
            fatalError("Malformed tile did not fail closed")
        } catch {}
        print("Real public Zaozhuang road tile decoded: \(roads.count) road segments; malformed tile rejected")
    }
}
