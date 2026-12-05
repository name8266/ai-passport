import Foundation

@main struct ValhallaRouteFixture {
    static func main() async throws {
        let shape = "_lanaA_ssw~Eo}@??o}@?o}@"
        func sample(_ type: Int, index: Int = 1) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "trip": ["status": 0, "summary": ["length": 0.48], "legs": [
                    ["shape": shape, "maneuvers": [["type": 1, "begin_shape_index": 0],
                                                    ["type": type, "begin_shape_index": index],
                                                    ["type": 4, "begin_shape_index": 3]]]
                ]]
            ])
        }
        let plan = try ValhallaMotorcycleRouter.decode(sample(10))
        precondition(plan.points.count == 4)
        precondition(plan.points.first == RideCoordinate(lat: 34.85, lon: 117.32))
        precondition(plan.cues == [.init(shapeIndex: 1, kind: 2)])
        precondition(plan.distanceMeters == 480)
        do {
            _ = try ValhallaMotorcycleRouter.decode(sample(26))
            fatalError("Roundabout should not be presented as a normal right turn")
        } catch ValhallaMotorcycleRouter.NetworkError.unsupportedTurn {}
        do {
            _ = try ValhallaMotorcycleRouter.decode(sample(10, index: 100))
            fatalError("Out of bounds maneuver accepted")
        } catch ValhallaMotorcycleRouter.NetworkError.badService {}
        precondition(ValhallaMotorcycleRouter(endpoint: URL(string: "http://router.example/route")!) == nil)
        precondition(ValhallaMotorcycleRouter(endpoint: URL(string: "https://router.example/route")!) != nil)
        print("Motorcycle route geometry, exact maneuver, HTTPS and unsupported junction handling PASS")
    }
}
