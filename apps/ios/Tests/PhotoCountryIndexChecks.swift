import Foundation

@main struct PhotoCountryIndexChecks {
    static func main() async throws {
        var checks = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            checks += 1
        }
        let synthetic = Data("""
        {"type":"FeatureCollection","features":[
          {"type":"Feature","properties":{"iso":"FR"},"geometry":{"type":"Polygon","coordinates":[
            [[0,0],[10,0],[10,10],[0,10],[0,0]],[[2,2],[2,6],[6,6],[6,2],[2,2]]]}},
          {"type":"Feature","properties":{"iso":"IT"},"geometry":{"type":"MultiPolygon","coordinates":[
            [[[3,3],[5,3],[5,5],[3,5],[3,3]]],[[[10,0],[14,0],[14,10],[10,10],[10,0]]]]}},
          {"type":"Feature","properties":{"iso":"FR"},"geometry":{"type":"Polygon","coordinates":[
            [[7,3],[7,7],[9,7],[9,3],[7,3]]]}},
          {"type":"Feature","properties":{"iso":"DE"},"geometry":{"type":"Polygon","coordinates":[
            [[-2,-2],[1,-2],[1,1],[-2,1],[-2,-2]]]}},
          {"type":"Feature","properties":{"iso":"FJ"},"geometry":{"type":"Polygon","coordinates":[
            [[179,-5],[-179,-5],[-179,5],[179,5],[179,-5]],
            [[-179.7,-1],[179.7,-1],[179.7,1],[-179.7,1],[-179.7,-1]]]}},
          {"type":"Feature","properties":{"iso":"JP"},"geometry":{"type":"Polygon","coordinates":[
            [[60,0],[58,2],[60,4],[62,2],[60,0]]]}},
          {"type":"Feature","properties":{"iso":"ZZ"},"geometry":{"type":"Polygon","coordinates":[
            [[-15,-15],[-12,-15],[-12,-12],[-15,-12],[-15,-15]]]}}
        ]}
        """.utf8)
        let small = try PhotoCountryIndex(data: synthetic)
        func expect(_ lat: Double, _ lon: Double, _ country: String?, _ detail: String) {
            check(small.countryID(latitude: lat, longitude: lon) == country, detail)
        }
        expect(1, 4, "FR", "Outer ring")
        expect(4, 2.5, nil, "Unclaimed hole")
        expect(4, 2, nil, "Hole edge")
        expect(4, 4, "IT", "Enclave")
        expect(4, 12, "IT", "Another part of the same country")
        expect(5, 10, nil, "Shared border")
        expect(5, 9.9999, "FR", "West side of border")
        expect(5, 10.0001, "IT", "East side of border")
        expect(0, 7, nil, "Horizontal border")
        expect(10, 10, nil, "Shared vertex")
        expect(4, 8, "FR", "Overlapping areas with same country")
        expect(0.5, 0.5, nil, "Contradictory matches")
        expect(-1, -1, "DE", "Negative coordinates")
        expect(-14, -14, nil, "Out-of-catalog feature")
        expect(2, 60, "JP", "Ray crosses a vertex")
        expect(3, 61, nil, "Diagonal boundary")
        expect(3, 179.5, "FJ", "West of date line")
        expect(3, -179.5, "FJ", "East of date line")
        expect(3, -180, "FJ", "Date line at -180")
        expect(3, 180, "FJ", "Date line at +180")
        expect(0, 180, nil, "Date line hole")
        expect(0, -179.5, "FJ", "Date line island beside hole")
        expect(3, 95, nil, "No false match across the opposite hemisphere")
        expect(90, -180, nil, "North pole")
        expect(-90, 180, nil, "South pole")
        for invalid in [Double.nan, .infinity, -.infinity, 181, -181] {
            expect(invalid, 3, nil, "Invalid latitude")
            expect(3, invalid, nil, "Invalid longitude")
        }
        for corrupt in ["", "{}", """
            {"type":"FeatureCollection","features":[{"properties":{"iso":"FR"},"geometry":{
            "type":"Polygon","coordinates":[[[0,0],[2,2],[2,1],[0,4]]]}}]}
            """] {
            do {
                _ = try PhotoCountryIndex(data: Data(corrupt.utf8))
                preconditionFailure("Expected corrupt map to fail")
            } catch { checks += 1 }
        }
        let cancelled = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try PhotoCountryIndex(data: synthetic)
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancelled build did not stop")
        } catch is CancellationError { checks += 1 }

        let file = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson")!
        let data = try Data(contentsOf: file)
        let start = ContinuousClock.now
        let map = try PhotoCountryIndex(data: data)
        let build = start.duration(to: .now)
        let fixtures: [(Double, Double, String?)] = [
            (48.8566, 2.3522, "FR"), (42.36, -71.06, "US"), (29.76, -95.37, "US"),
            (31.63, -7.99, "MA"), (-23.55, -46.63, "BR"), (35.68, 139.69, "JP"),
            (41.902, 12.433, "VA"), (41.89, 12.49, "IT"), (-29.56, 28.18, "LS"),
            (-26.2, 28.04, "ZA"), (66, 179.99, "RU"), (66, -179.99, "RU"),
            (0, 0, nil), (30, -40, nil), (0, -160, nil), (72, -42, nil)
        ]
        for (lat, lon, id) in fixtures {
            check(map.countryID(latitude: lat, longitude: lon) == id, "Unexpected result for synthetic point \(lat), \(lon)")
        }
        // Probe polygon interiors on a regular grid so tiny states count too.
        // A catalog ID in a GeoJSON property alone does not establish coverage.
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var reached = Set<String>()
        for feature in root["features"] as! [[String: Any]] {
            let code = (feature["properties"] as! [String: String])["iso"]!
            guard CountryRepository.country(id: code) != nil, !reached.contains(code) else { continue }
            let geometry = feature["geometry"] as! [String: Any]
            let coords = geometry["coordinates"]!
            let parts = coords as? [[[[Double]]]] ?? [coords as! [[[Double]]]]
            probe: for part in parts {
                let x = part[0].map { $0[0] }, y = part[0].map { $0[1] }
                let west = x.min()!, south = y.min()!, dx = x.max()! - west, dy = y.max()! - south
                for row in 1...10 {
                    for column in 1...10 {
                        let lat = south + dy * Double(row) / 11
                        let lon = west + dx * Double(column) / 11
                        if map.countryID(latitude: lat, longitude: lon) == code {
                            reached.insert(code)
                            break probe
                        }
                    }
                }
            }
        }
        let missing = Set(CountryRepository.countries.map(\.id)).subtracting(reached)
        check(missing.isEmpty, "Unreachable catalog countries \(missing.sorted())")
        let scanStart = ContinuousClock.now
        var matched = 0
        for i in 0..<100_000 {
            let (lat, lon, _) = fixtures[i % fixtures.count]
            if map.countryID(latitude: lat, longitude: lon) != nil { matched += 1 }
        }
        check(matched == 75_000, "Repeated queries changed the result")
        print("Passed \(checks) country checks. \(reached.count) catalog IDs reachable. Index \(build), 100,000 lookups \(scanStart.duration(to: .now)).")
    }
}
