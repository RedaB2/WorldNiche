import Foundation

/// A read-only spatial index over WorldNiche's bundled Natural Earth polygons.
/// It stores no query locations. Approximate coastlines and missing territories
/// can leave a photo unmatched. Never guess the nearest country.
nonisolated struct PhotoCountryIndex: Sendable {
    private struct Collection: Decodable {
        let type: String
        let features: [Feature]
    }

    private struct Feature: Decodable {
        struct Properties: Decodable { let iso: String }
        let properties: Properties
        let geometry: Geometry
    }

    private struct Geometry: Decodable {
        private enum Keys: CodingKey { case type, coordinates }
        let polygons: [[[Point]]]

        init(from decoder: Decoder) throws {
            try Task.checkCancellation()
            let container = try decoder.container(keyedBy: Keys.self)
            switch try container.decode(String.self, forKey: .type) {
            case "Polygon":
                polygons = [try container.decode([[Point]].self, forKey: .coordinates)]
            case "MultiPolygon":
                polygons = try container.decode([[[Point]]].self, forKey: .coordinates)
            default:
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    private struct Point: Decodable, Equatable {
        var x: Double
        let y: Double

        init(from decoder: Decoder) throws {
            var pair = try decoder.unkeyedContainer()
            x = try pair.decode(Double.self)
            y = try pair.decode(Double.self)
            guard (-180...180).contains(x), (-90...90).contains(y) else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    private enum Position { case outside, inside, boundary }

    private struct Segment {
        let a: Point
        let b: Point
    }

    private struct Ring {
        let west, east, south, north: Double
        private let firstBand: Int
        private let bands: [[Segment]]

        init(_ points: [Point]) throws {
            guard points.count >= 4, let first = points.first, first == points.last else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var left = first.x, right = first.x, bottom = first.y, top = first.y
            var path = points
            // Natural Earth already splits most dateline crossings. Unwrap
            // unsplit rings too, so a narrow island never spans the whole map.
            for i in 1..<path.count {
                let delta = path[i].x - path[i - 1].x
                if delta > 180 { path[i].x -= 360 }
                if delta < -180 { path[i].x += 360 }
                let point = path[i]
                left = min(left, point.x)
                right = max(right, point.x)
                bottom = min(bottom, point.y)
                top = max(top, point.y)
            }
            guard path.last == first, right > left, right - left <= 360, top > bottom else {
                throw CocoaError(.fileReadCorruptFile)
            }
            west = left
            east = right
            south = bottom
            north = top
            // A horizontal ray can only intersect edges touching its latitude.
            // In a continental polygon this skips thousands of unrelated edges.
            firstBand = Self.band(bottom)
            var rows = [[Segment]](repeating: [], count: Self.band(top) - firstBand + 1)
            for (a, b) in zip(path, path.dropFirst()) where a != b {
                let segment = Segment(a: a, b: b)
                for band in Self.band(min(a.y, b.y))...Self.band(max(a.y, b.y)) {
                    rows[band - firstBand].append(segment)
                }
            }
            bands = rows
        }

        private static func band(_ latitude: Double) -> Int { Int((latitude + 90) * 2) }

        func position(x: Double, y: Double) -> Position {
            guard y >= south, y <= north else { return .outside }
            let longitude = x < west ? x + 360 : (x > east ? x - 360 : x)
            guard longitude >= west, longitude <= east else { return .outside }
            var inside = false
            for edge in bands[Self.band(y) - firstBand] {
                let a = edge.a, b = edge.b
                guard y >= min(a.y, b.y), y <= max(a.y, b.y), longitude <= max(a.x, b.x) else { continue }
                let dx = b.x - a.x, dy = b.y - a.y
                let cross = dx * (y - a.y) - dy * (longitude - a.x)
                if longitude >= min(a.x, b.x), abs(cross) <= 1e-10 * max(abs(dx), abs(dy)) {
                    return .boundary
                }
                // Half-open endpoints count a ray passing exactly through a
                // vertex once. Horizontal edges only matter on the boundary.
                if (a.y > y) != (b.y > y), (cross > 0) == (dy > 0) { inside.toggle() }
            }
            return inside ? .inside : .outside
        }
    }

    private struct Polygon {
        let country: String
        let outer: Ring
        let holes: [Ring]

        func position(x: Double, y: Double) -> Position {
            let position = outer.position(x: x, y: y)
            guard position == .inside else { return position }
            for hole in holes {
                switch hole.position(x: x, y: y) {
                case .inside: return .outside
                case .boundary: return .boundary
                case .outside: continue
                }
            }
            return .inside
        }
    }

    private let polygons: [Polygon]
    private let cells: [[Int]]

    // Two-degree grid. Cell 0 straddles the longitude wrap at ±180°.
    private static func column(_ x: Double) -> Int { Int(floor((x + 180) / 2)) }
    private static func row(_ y: Double) -> Int { min(89, Int((y + 90) / 2)) }
    private static func cell(_ column: Int, _ row: Int) -> Int { row * 180 + (column + 180) % 180 }

    init(data: Data) throws {
        try Task.checkCancellation()
        let map = try JSONDecoder().decode(Collection.self, from: data)
        guard map.type == "FeatureCollection" else { throw CocoaError(.fileReadCorruptFile) }
        let catalog = Set(CountryRepository.countries.map(\.id))
        var polygons: [Polygon] = []
        var cells = [[Int]](repeating: [], count: 90 * 180)
        for feature in map.features where catalog.contains(feature.properties.iso) {
            try Task.checkCancellation()
            for path in feature.geometry.polygons {
                guard let first = path.first else { throw CocoaError(.fileReadCorruptFile) }
                let outer = try Ring(first)
                let index = polygons.count
                polygons.append(Polygon(country: feature.properties.iso, outer: outer, holes: try path.dropFirst().map(Ring.init)))
                for y in Self.row(outer.south)...Self.row(outer.north) {
                    for x in Self.column(outer.west)...Self.column(outer.east) {
                        cells[Self.cell(x, y)].append(index)
                    }
                }
            }
        }
        guard !polygons.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        self.polygons = polygons
        self.cells = cells
    }

    func countryID(latitude: Double, longitude: Double) -> String? {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        let key = Self.cell(Self.column(longitude), Self.row(latitude))
        var found: String?
        for index in cells[key] {
            let polygon = polygons[index]
            switch polygon.position(x: longitude, y: latitude) {
            case .outside: continue
            case .boundary: return nil
            case .inside:
                if let found, found != polygon.country { return nil }
                found = polygon.country
            }
        }
        return found
    }
}
