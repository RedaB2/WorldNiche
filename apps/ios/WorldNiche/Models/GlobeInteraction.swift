import Foundation
import CoreGraphics
import simd

/// Keeps north upright while turning, including after repeated diagonal drags.
struct GlobeOrientation {
    private(set) var latitude: Double
    private(set) var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = min(85, max(-85, latitude)) * .pi / 180
        self.longitude = longitude * .pi / 180
    }

    init(quaternion: simd_quatf) {
        let center = quaternion.inverse.act(SIMD3<Float>(0, 0, 1))
        self.init(latitude: asin(Double(min(1, max(-1, center.y)))) * 180 / .pi,
                  longitude: atan2(Double(center.x), Double(center.z)) * 180 / .pi)
    }

    var quaternion: simd_quatf {
        simd_quatf(angle: Float(latitude), axis: SIMD3<Float>(1, 0, 0)) *
            simd_quatf(angle: Float(-longitude), axis: SIMD3<Float>(0, 1, 0))
    }

    func rotated(horizontal: Double, vertical: Double) -> Self {
        var result = self
        result.latitude = min(85 * .pi / 180, max(-85 * .pi / 180, latitude + vertical))
        result.longitude = (longitude - horizontal).remainder(dividingBy: 2 * .pi)
        return result
    }

    /// Turns the short way round for a reset or a recentered preview.
    func interpolated(to destination: Self, fraction t: Double) -> Self {
        let eased = GlobeFlight.smooth(t)
        let longitudeChange = (destination.longitude - longitude).remainder(dividingBy: 2 * .pi)
        return rotated(horizontal: -longitudeChange * eased, vertical: (destination.latitude - latitude) * eased)
    }

    /// Screen-distance rotation has independent axes and no surface-projection singularity.
    func dragging(from start: CGPoint, to end: CGPoint, in size: CGSize, viewport: GlobeViewport) -> Self {
        let diameter = viewport.diameter(in: size)
        guard diameter > 0, start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return self }
        let radiansPerPoint = 2 * viewport.scale / diameter
        return rotated(horizontal: (end.x - start.x) * radiansPerPoint,
                       vertical: (end.y - start.y) * radiansPerPoint)
    }

}

/// The sphere has radius one. Screen coordinates are measured in view points.
struct GlobeViewport {
    static let initialScale = 1.18
    static let minimumScale = initialScale / 4
    static let maximumScale = 1.65
    private(set) var scale = initialScale
    private(set) var offset = CGPoint.zero
    var horizon = false

    // Explore lets the edges of the world extend beyond the screen. Keep
    // rendering, touch projection, panning limits and inertia on one scale.
    func diameter(in size: CGSize) -> CGFloat {
        horizon ? size.height * Self.initialScale / 1.1 : min(size.width, size.height)
    }

    var zoomPercent: Int { Int((Self.initialScale / scale * 100).rounded()) }

    func scenePoint(at point: CGPoint, in size: CGSize) -> CGPoint {
        let diameter = max(1, diameter(in: size))
        return CGPoint(x: (point.x - size.width / 2) * 2 * scale / diameter - offset.x,
                       y: -(point.y - size.height / 2) * 2 * scale / diameter - offset.y)
    }

    /// The inverse of `scenePoint`. Depth does not matter to an orthographic camera.
    func screenPoint(of point: SIMD3<Float>, in size: CGSize) -> CGPoint {
        let radius = diameter(in: size) / (2 * scale)
        return CGPoint(x: size.width / 2 + (CGFloat(point.x) + offset.x) * radius,
                       y: size.height / 2 - (CGFloat(point.y) + offset.y) * radius)
    }

    func surfacePoint(at point: CGPoint, in size: CGSize, clampToEdge: Bool = false) -> SIMD3<Float>? {
        var p = scenePoint(at: point, in: size)
        let distance = hypot(p.x, p.y)
        guard distance <= 1 || clampToEdge else { return nil }
        if distance > 0.9999 { p.x *= 0.9999 / distance; p.y *= 0.9999 / distance }
        return SIMD3<Float>(Float(p.x), Float(p.y), Float(sqrt(max(0, 1 - p.x * p.x - p.y * p.y))))
    }

    mutating func zoom(by magnification: Double, around point: CGPoint, in size: CGSize) {
        transform(from: point, to: point, magnification: magnification, in: size)
    }

    mutating func move(by translation: CGPoint, in size: CGSize) {
        transform(from: .zero, to: translation, magnification: 1, in: size)
    }

    /// Apply scale and centroid movement together from one touch snapshot, not callback deltas.
    mutating func transform(from start: CGPoint, to end: CGPoint, magnification: Double, in size: CGSize,
                            interactiveHeight: CGFloat? = nil) {
        let diameter = diameter(in: size)
        guard magnification.isFinite, magnification > 0, diameter > 0,
              start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return }
        let anchor = scenePoint(at: start, in: size)
        scale = min(Self.maximumScale, max(Self.minimumScale, scale / magnification))
        offset = CGPoint(x: (end.x - size.width / 2) * 2 * scale / diameter - anchor.x,
                         y: -(end.y - size.height / 2) * 2 * scale / diameter - anchor.y)
        constrain(to: size, interactiveHeight: interactiveHeight)
    }

    // Project the closest point in the tappable rectangle into scene coordinates.
    // Explore draws below the controls, so this rectangle can be shorter than the
    // scene. Retain enough of the sphere to grab even at the smallest zoom.
    mutating func constrain(to size: CGSize, interactiveHeight: CGFloat? = nil) {
        let radius = diameter(in: size) / (2 * scale)
        let height = min(size.height, interactiveHeight ?? size.height)
        guard radius > 0, size.width > 0, height > 0 else { return }
        let halfWidth = size.width / (2 * radius)
        let top = size.height / (2 * radius)
        let bottom = top - height / radius
        let closest = CGPoint(x: min(halfWidth, max(-halfWidth, offset.x)), y: min(top, max(bottom, offset.y)))
        let excess = CGPoint(x: offset.x - closest.x, y: offset.y - closest.y)
        let distance = hypot(excess.x, excess.y)
        let limit = horizon ? min(0.85, max(0.4, 1 - 44 / radius)) : 0.85
        if distance > limit {
            offset = CGPoint(x: closest.x + excess.x * limit / distance, y: closest.y + excess.y * limit / distance)
        }
    }

    func interpolated(to destination: Self, fraction: Double) -> Self {
        var result = self
        result.scale = exp(log(scale) + (log(destination.scale) - log(scale)) * fraction)
        result.offset = CGPoint(x: offset.x + (destination.offset.x - offset.x) * fraction,
                                y: offset.y + (destination.offset.y - offset.y) * fraction)
        return result
    }
}

/// Estimate release speed over a short time window, independent of the touch event rate.
struct GlobeDragVelocity {
    private var samples: [(point: CGPoint, time: TimeInterval)] = []

    mutating func record(_ point: CGPoint, at time: TimeInterval) {
        guard time.isFinite, point.x.isFinite, point.y.isFinite else { return }
        if let last = samples.last, time <= last.time { return }
        samples.append((point, time))
        while samples.count > 2 && samples[1].time < time - 0.1 { samples.removeFirst() }
    }

    func velocity(at time: TimeInterval) -> CGPoint {
        guard let first = samples.first, let last = samples.last,
              time - last.time <= 0.08, last.time - first.time > 0.001 else { return .zero }
        let duration = last.time - first.time
        let dx = (last.point.x - first.point.x) / duration
        let dy = (last.point.y - first.point.y) / duration
        let fraction = min(1, 900 / max(1, hypot(dx, dy)))
        return CGPoint(x: dx * fraction, y: dy * fraction)
    }
}

/// A brief release glide integrates velocity analytically and reaches zero speed exactly.
struct GlobeMomentum {
    static let duration = 0.36
    let started: TimeInterval
    private let initial: GlobeOrientation
    private let velocity: CGPoint

    init?(orientation: GlobeOrientation, velocity: CGPoint, viewport: GlobeViewport,
          size: CGSize, started: TimeInterval, reduceMotion: Bool) {
        let diameter = viewport.diameter(in: size)
        guard !reduceMotion, diameter > 0, velocity.x.isFinite, velocity.y.isFinite,
              hypot(velocity.x, velocity.y) > 120 else { return nil }
        self.initial = orientation
        self.started = started
        let factor = 2 * viewport.scale / diameter
        self.velocity = CGPoint(x: velocity.x * factor, y: velocity.y * factor)
    }

    func orientation(at time: TimeInterval) -> GlobeOrientation {
        let t = min(1, max(0, (time - started) / Self.duration))
        let travel = Self.duration / 4 * (1 - pow(1 - t, 4))
        return initial.rotated(horizontal: velocity.x * travel, vertical: velocity.y * travel)
    }
}

/// One spin of the globe and the plane above it. Both read the same elapsed time,
/// so the plane touches down exactly where and when the destination comes to rest.
///
/// The plane flies east. It hovers near the middle of the view while the world
/// turns beneath it, then descends over the last stretch of the turn.
struct GlobeFlight {
    static let cruisingSpeed = Double.pi
    static let longestLanding = 3.6
    private static let rampUp = 0.7
    private static let climb = 1.2
    private static let descent = 2.2
    /// View position over a unit sphere, above the marker and clear of the controls.
    private static let hover = SIMD2(-0.06, 0.27)

    /// Where the plane was already drawn when this flight took over.
    struct Departure {
        var position: SIMD2<Double>
        var lift: Double
        /// The ground track that led here, latest point first.
        var trail: [SIMD3<Float>] = []

        /// Joins from the left when no plane is on screen, as after a manual drag.
        static let entering = Self(position: SIMD2(-0.55, 0.2), lift: 1)
    }

    private struct Landing {
        let begun: TimeInterval
        let travel: Double
        let speed: Double
        let distance: Double
        let duration: TimeInterval
        let destination: GlobeOrientation
    }

    private let start: GlobeOrientation
    private let initialSpeed: Double
    private let departure: Departure
    private var landing: Landing?

    init(from start: GlobeOrientation, speed: Double = 0, departure: Departure = .entering) {
        self.start = start
        self.initialSpeed = min(Self.cruisingSpeed, max(0, speed))
        self.departure = departure
    }

    /// The plane arriving over a globe that is already showing its destination.
    static func approach(to destination: GlobeOrientation) -> Self {
        let distance = 110 * Double.pi / 180
        // Come over the left limb a little above center. Following the country's
        // own parallel would lead around the pole at high latitudes.
        let limb = asin(min(0.9, 0.3 / cos(destination.latitude))) - asin(hover.y)
        var flight = Self(from: destination.rotated(horizontal: distance, vertical: limb - destination.latitude),
                          departure: Departure(position: hover, lift: 1))
        flight.landing = Landing(begun: 0, travel: 0, speed: 0, distance: distance, duration: 1.7,
                                 destination: destination)
        return flight
    }

    static func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    /// Always continues east, far enough to slow down without braking hard.
    mutating func land(on destination: GlobeOrientation, at elapsed: TimeInterval) {
        let current = orientation(at: elapsed)
        let speed = speed(at: elapsed)
        let turn = 2 * Double.pi
        let shortest = turn * (2 - speed / Self.cruisingSpeed) / 3
        let ahead = (destination.longitude - current.longitude - shortest).truncatingRemainder(dividingBy: turn)
        let extra = ahead < 0 ? ahead + turn : ahead
        landing = Landing(begun: elapsed, travel: travel(at: elapsed), speed: speed, distance: shortest + extra,
                          duration: Self.longestLanding - 1.2 * (1 - extra / turn), destination: destination)
    }

    var isCruising: Bool { landing == nil }

    /// Nil while cruising, because a wait has no known end.
    var duration: TimeInterval? { landing.map { $0.begun + $0.duration } }

    func isComplete(at elapsed: TimeInterval) -> Bool { duration.map { elapsed >= $0 } ?? false }

    /// 0 at the start of the landing, 1 at rest.
    func landingProgress(at elapsed: TimeInterval) -> Double {
        landing.map { min(1, max(0, (elapsed - $0.begun) / $0.duration)) } ?? 0
    }

    /// Radians turned since the start, never decreasing.
    func travel(at elapsed: TimeInterval) -> Double {
        let t = max(0, elapsed)
        guard let landing, t >= landing.begun else {
            let ramped = t < Self.rampUp ? t * t / (2 * Self.rampUp) : t - Self.rampUp / 2
            return initialSpeed * t + (Self.cruisingSpeed - initialSpeed) * ramped
        }
        // Speed peaks in the first third, then eases off. Both terms end with
        // no speed and no braking force, so there is nothing to snap to.
        let u = landingProgress(at: t)
        let left = 1 - u
        return landing.travel + landing.distance * (1 - left * left * left * (1 + 3 * u))
            + landing.speed * landing.duration * u * left * left * left
    }

    func speed(at elapsed: TimeInterval) -> Double {
        let t = max(0, elapsed)
        guard let landing, t >= landing.begun else {
            return initialSpeed + (Self.cruisingSpeed - initialSpeed) * min(1, t / Self.rampUp)
        }
        let u = landingProgress(at: t)
        return (1 - u) * (1 - u) * (12 * landing.distance * u / landing.duration + landing.speed * (1 - 4 * u))
    }

    func orientation(at elapsed: TimeInterval) -> GlobeOrientation {
        guard let landing, elapsed >= landing.begun else {
            return start.rotated(horizontal: -travel(at: elapsed), vertical: 0)
        }
        if isComplete(at: elapsed) { return landing.destination }
        let u = landingProgress(at: elapsed)
        let eased = 1 - (1 - u) * (1 - u) * (1 - u) * (1 + 3 * u)
        return start.rotated(horizontal: -travel(at: elapsed),
                             vertical: (landing.destination.latitude - start.latitude) * eased)
    }

    private func climbed(at elapsed: TimeInterval) -> Double { Self.smooth(travel(at: elapsed) / Self.climb) }

    /// A long spin can pass the destination twice. Reveal it only on the last approach.
    func isOnFinalApproach(at elapsed: TimeInterval) -> Bool {
        guard let landing else { return false }
        return landing.travel + landing.distance - travel(at: elapsed) <= .pi
    }

    /// Measured in ground covered instead of time, so the plane levels out as it touches down.
    private func height(at elapsed: TimeInterval) -> Double {
        guard let landing, elapsed >= landing.begun else { return 1 }
        if isComplete(at: elapsed) { return 0 }
        let remaining = landing.travel + landing.distance - travel(at: elapsed)
        return Self.smooth(remaining / min(Self.descent, landing.distance))
    }

    /// 0 on the ground, 1 at cruising height.
    func lift(at elapsed: TimeInterval) -> Double {
        (departure.lift + (1 - departure.lift) * climbed(at: elapsed)) * height(at: elapsed)
    }

    /// The plane over the unit sphere, seen from this flight's own orientation.
    func planePosition(at elapsed: TimeInterval) -> SIMD2<Double> {
        (departure.position + (Self.hover - departure.position) * climbed(at: elapsed)) * height(at: elapsed)
    }

    /// The place on Earth beneath the plane.
    func groundPoint(at elapsed: TimeInterval) -> SIMD3<Float> {
        let position = planePosition(at: elapsed)
        let depth = sqrt(max(0, 1 - simd_length_squared(position)))
        return orientation(at: elapsed).quaternion.inverse
            .act(SIMD3(Float(position.x), Float(position.y), Float(depth)))
    }

    /// The ground track behind the plane, latest point first. It is fixed to
    /// the world, so it stays put once the globe is still.
    func trail(at elapsed: TimeInterval) -> [SIMD3<Float>] {
        let limit = 2.6
        let now = min(max(0, elapsed), duration ?? .infinity)
        let end = travel(at: now)
        var points = [groundPoint(at: now)]
        var time = now
        while time > 0 {
            time = max(0, time - 1.0 / 120)
            points.append(groundPoint(at: time))
            if end - travel(at: time) > limit { return points }
        }
        var length = Float(end)
        for (previous, point) in zip(departure.trail, departure.trail.dropFirst()) {
            length += simd_distance(previous, point)
            if length > Float(limit) { break }
            points.append(point)
        }
        return points
    }

    /// The part of a route worth drawing, in view coordinates. It stops short of
    /// the limb, where dots bunch up, and before a parallel doubles back over a pole.
    static func visible(_ route: [SIMD3<Float>]) -> ArraySlice<SIMD3<Float>> {
        var left = Float.infinity
        return route.prefix { point in
            defer { left = min(left, point.x) }
            return point.z > 0.2 && point.x <= left + 0.0001
        }
    }
}
