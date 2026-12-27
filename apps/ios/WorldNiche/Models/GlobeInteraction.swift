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

    static let cruisingSpeed = Double.pi

    /// Blend a continuing turn into a landing without pausing or changing
    /// direction. The additional term preserves the initial angular velocity
    /// and drops to zero with zero slope at the destination.
    func interpolated(to destination: Self, fraction t: Double, extraTurn: Double, initialTravel: Double) -> Self {
        let eased = t * t * (3 - 2 * t)
        let longitudeChange = (destination.longitude - longitude).remainder(dividingBy: 2 * .pi)
        let carry = initialTravel * t * (1 - t) * (1 - t)
        return rotated(horizontal: (extraTurn - longitudeChange) * eased + carry,
                       vertical: (destination.latitude - latitude) * eased)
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
