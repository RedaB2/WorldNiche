import CoreGraphics
import Foundation
import simd

/// Country outlines as unit vectors, simplified for a globe that turns every
/// frame. Hit tests and photo matching keep using the full outlines.
nonisolated struct ReplayWorld: Sendable {
    struct Ring: Sendable {
        let points: [SIMD3<Float>]
        /// False where an edge only closes a shape along the date line or the pole.
        let drawn: [Bool]
        let center: SIMD3<Float>
        /// Cosine and sine of the angle around the center that contains the ring.
        let reach: SIMD2<Float>
    }
    struct Land: Sendable {
        let country: String
        let rings: [Ring]
    }

    let lands: [Land]
    let places: [String: ReplayPlace]

    static func vector(_ latitude: Double, _ longitude: Double) -> SIMD3<Float> {
        let a = latitude * .pi / 180, b = longitude * .pi / 180
        return SIMD3(Float(cos(a) * sin(b)), Float(sin(a)), Float(cos(a) * cos(b)))
    }

    init(geography: Data, centers: [String: (latitude: Double, longitude: Double)], tolerance: Double = 0.1) throws {
        struct Collection: Decodable { let features: [Feature] }
        struct Feature: Decodable {
            struct Properties: Decodable { let iso: String }
            struct Geometry: Decodable {
                enum Keys: CodingKey { case type, coordinates }
                let polygons: [[[[Double]]]]
                init(from decoder: Decoder) throws {
                    let fields = try decoder.container(keyedBy: Keys.self)
                    polygons = try fields.decode(String.self, forKey: .type) == "Polygon"
                        ? [fields.decode([[[Double]]].self, forKey: .coordinates)]
                        : fields.decode([[[[Double]]]].self, forKey: .coordinates)
                }
            }
            let properties: Properties
            let geometry: Geometry
        }
        let features = try JSONDecoder().decode(Collection.self, from: geography).features
        var widest = [String: Double]()
        lands = features.map { feature in
            let country = feature.properties.iso
            let outlines = feature.geometry.polygons.joined().compactMap { ring -> (points: [CGPoint], size: Double)? in
                let points = ring.compactMap { $0.count > 1 ? CGPoint(x: $0[0], y: $0[1]) : nil }
                guard points.count > 3 else { return nil }
                let xs = points.map(\.x), ys = points.map(\.y)
                let height = ys.max()! - ys.min()!
                let width = (xs.max()! - xs.min()!) * cos((ys.max()! + ys.min()!) / 2 * .pi / 180)
                return (points, max(width, height))
            }
            // Leave out specks, but never the largest shape of a small country.
            let largest = outlines.map(\.size).max() ?? 0
            widest[country] = max(widest[country] ?? 0, largest)
            let rings = outlines.filter { $0.size >= min(0.2, largest) }
                .map { Self.ring(Self.simplify($0.points, min(tolerance, $0.size / 25))) }
            return Land(country: country, rings: rings)
        }
        places = Dictionary(uniqueKeysWithValues: centers.map {
            ($0.key, ReplayPlace(latitude: $0.value.latitude, longitude: $0.value.longitude, extent: widest[$0.key] ?? 1))
        })
    }

    private static func ring(_ outline: [CGPoint]) -> Ring {
        var points = [SIMD3<Float>](), drawn = [Bool]()
        for (index, point) in outline.enumerated() {
            guard index > 0 else {
                points.append(vector(point.y, point.x)); drawn.append(false)
                continue
            }
            let last = outline[index - 1]
            let cut = abs(point.x) > 179.8 && abs(last.x) > 179.8 || point.y < -89 || last.y < -89
            // Split long edges so they follow the sphere.
            let steps = max(1, Int((max(abs(point.x - last.x), abs(point.y - last.y)) / 4).rounded(.up)))
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                points.append(vector(last.y + (point.y - last.y) * t, last.x + (point.x - last.x) * t))
                drawn.append(!cut)
            }
        }
        let sum = points.reduce(SIMD3<Float>.zero, +)
        let center = simd_length(sum) > 0.001 ? simd_normalize(sum) : points[0]
        let cosine = points.reduce(Float(1)) { min($0, simd_dot($1, center)) }
        return Ring(points: points, drawn: drawn, center: center,
                    reach: SIMD2(cosine, sqrt(max(0, 1 - cosine * cosine))))
    }

    /// Douglas and Peucker, without recursion.
    private static func simplify(_ points: [CGPoint], _ tolerance: Double) -> [CGPoint] {
        // A closed ring starts and ends on one point. Split it at the farthest.
        let first = points[0]
        let far = points.indices.max { hypot(points[$0].x - first.x, points[$0].y - first.y) < hypot(points[$1].x - first.x, points[$1].y - first.y) }!
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true; keep[far] = true; keep[points.count - 1] = true
        var ranges = [(0, far), (far, points.count - 1)]
        while let (start, end) = ranges.popLast() {
            guard end - start > 1 else { continue }
            let a = points[start], b = points[end], dx = b.x - a.x, dy = b.y - a.y, length = max(hypot(dx, dy), 1e-9)
            var farthest = start, distance = 0.0
            for index in (start + 1)..<end {
                let p = points[index], d = abs((p.x - a.x) * dy - (p.y - a.y) * dx) / length
                if d > distance { distance = d; farthest = index }
            }
            guard distance > tolerance else { continue }
            keep[farthest] = true
            ranges.append((start, farthest)); ranges.append((farthest, end))
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }
}
