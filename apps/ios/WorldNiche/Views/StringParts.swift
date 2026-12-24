import SwiftUI

// The string, its pegs and the way things swing on it. Profile and Journal share these.

enum Twine {
    static let light = Color(red: 0.95, green: 0.87, blue: 0.72)
    static let trail = Color(red: 0.73, green: 0.47, blue: 0.33)
    /// Twine against the page rather than a photo.
    static let onPaper = Color(red: 0.79, green: 0.65, blue: 0.48)
}

/// A damped spring solved for any moment, so a dropped frame never changes the motion.
struct DampedSpring: Equatable {
    var stiffness: Double
    var damping: Double
    var value = 0.0
    var velocity = 0.0
    var start = Date.distantPast

    func state(at date: Date) -> (value: Double, velocity: Double) {
        let t = date.timeIntervalSince(start)
        guard t >= 0 else { return (value, 0) }
        let decay = damping / 2
        let rate = (stiffness - decay * decay).squareRoot()
        let b = (velocity + decay * value) / rate
        let fade = exp(-decay * t), c = cos(rate * t), s = sin(rate * t)
        let x = fade * (value * c + b * s)
        return (x, fade * ((b * rate - decay * value) * c - (value * rate + decay * b) * s))
    }

    mutating func push(_ change: Double, limit: Double, at date: Date) {
        let now = state(at: date)
        value = now.value
        velocity = min(limit, max(-limit, now.velocity + change))
        start = date
    }
}

/// A spring that keeps its speed when its target moves.
struct SpringFollower {
    private(set) var target = 0.0
    private var spring: DampedSpring

    init(stiffness: Double, damping: Double) { spring = DampedSpring(stiffness: stiffness, damping: damping) }

    func state(at date: Date) -> (position: Double, velocity: Double) {
        let now = spring.state(at: date)
        return (target + now.value, now.velocity)
    }

    func isSettled(at date: Date) -> Bool {
        let now = spring.state(at: date)
        return abs(now.value) < 0.1 && abs(now.velocity) < 1
    }

    mutating func aim(at next: Double, date: Date) {
        guard next != target else { return }
        restart(from: state(at: date), date: date, target: next)
    }

    mutating func tune(stiffness: Double, damping: Double, date: Date) {
        let now = state(at: date)
        spring.stiffness = stiffness
        spring.damping = damping
        restart(from: now, date: date, target: target)
    }

    /// Move the page under it without any visible motion.
    mutating func shift(by distance: Double) { target += distance }

    mutating func jump(to next: Double) {
        target = next
        spring.value = 0
        spring.velocity = 0
        spring.start = .distantPast
    }

    mutating func push(_ change: Double, limit: Double, date: Date) { spring.push(change, limit: limit, at: date) }

    private mutating func restart(from now: (position: Double, velocity: Double), date: Date, target next: Double) {
        target = next
        spring.value = now.position - next
        spring.velocity = now.velocity
        spring.start = date
    }
}

/// Where a folding screen divides, if it does.
struct ScreenHinge: Equatable {
    var fold: CGRect?
    var isBent = false

    init(_ bounds: GeometryProxy) {
        guard #available(iOS 27.1, *),
              let region = bounds.reservedRegions(kind: .division, options: .includeInactive).first else { return }
        fold = region.frame
        isBent = region.isActive
    }
}

struct StringPeg: View {
    var width: CGFloat = 8
    var height: CGFloat = 19
    var isMarked = false

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(LinearGradient(colors: isMarked ? [Palette.clayFill, Palette.clayFill]
                                    : [Color(red: 0.86, green: 0.68, blue: 0.42), Color(red: 0.74, green: 0.54, blue: 0.28)],
                                 startPoint: .leading, endPoint: .trailing))
            .overlay { Rectangle().fill(Color(white: 0.55)).frame(height: 2) }
            .frame(width: width, height: height)
            .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
    }
}

struct FirstStopTag: View {
    var unit: CGFloat = 1

    var body: some View {
        Text("First stop?")
            .font(.custom("Baskerville", fixedSize: 17 * unit))
            .foregroundStyle(Color(red: 0.48, green: 0.29, blue: 0.16))
            .frame(width: 112 * unit, height: 46 * unit)
            .background(Color(red: 0.95, green: 0.89, blue: 0.75), in: RoundedRectangle(cornerRadius: 5))
            .overlay(alignment: .top) {
                Circle().fill(Color(red: 0.43, green: 0.35, blue: 0.23)).frame(width: 6, height: 6).padding(.top, 4)
            }
            .shadow(color: .black.opacity(0.25), radius: 4, y: 3)
    }
}

/// Stamps drawn once and kept as images, so a swinging stamp only moves.
@MainActor
enum StampPictures {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    /// `width` is the paper itself. The picture adds room for its shadow.
    static func picture(_ country: Country, index: Int, width: CGFloat, scale: CGFloat, dark: Bool) -> UIImage {
        let key = "\(country.id)-\(StampBookArtwork.style(index))-\(Int(width * scale))-\(dark)" as NSString
        if let saved = cache.object(forKey: key) { return saved }
        let unit = width * 129 / 108
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let ground = UIColor(Palette.paper).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        let image = UIGraphicsImageRenderer(size: CGSize(width: unit, height: unit * 150 / 129), format: format).image {
            StampBookArtwork.straight(country, index: index, in: $0.cgContext, unit: unit, ground: ground)
        }
        cache.setObject(image, forKey: key)
        return image
    }
}
