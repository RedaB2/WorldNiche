import CoreText
import UIKit
import simd

/// Pictures prepared once, before a replay starts.
nonisolated struct ReplayArt: @unchecked Sendable {
    /// Images are immutable once made.
    var stamps = [String: CGImage]()
    var photos = [UUID: CGImage]()
    /// A few more for the opening, when photos fall into the globe.
    var falling = [CGImage]()
    var logo: CGImage?
}

/// Draws one moment of a replay. The screen and the shared video both use it,
/// so they always match. It keeps no state and can run on any thread.
nonisolated struct ReplayPainter: @unchecked Sendable {
    struct Spin: Equatable, Sendable {
        var longitude = 0.0
        var latitude = 0.0
    }

    let world: ReplayWorld
    let story: ReplayStory
    var art: ReplayArt
    let names: [String: String]
    var showsPhotos = true
    /// The countries that get a stamp on screen. The rest still light up.
    let shelf: [ReplayStory.Stamp]
    private let slots: [String: Int]
    private let lit: [String: Double]

    static let shelfLimit = 9

    init(world: ReplayWorld, story: ReplayStory, art: ReplayArt, names: [String: String]) {
        self.world = world
        self.story = story
        self.art = art
        self.names = names
        let close = Set(story.stops.map(\.trip.country))
        let pressed = story.stamps.filter { close.contains($0.country) }, others = story.stamps.filter { !close.contains($0.country) }
        shelf = (pressed + others.prefix(max(0, Self.shelfLimit - pressed.count))).sorted { $0.lit < $1.lit }
        slots = Dictionary(uniqueKeysWithValues: shelf.enumerated().map { ($1.country, $0) })
        lit = Dictionary(uniqueKeysWithValues: story.stamps.map { ($0.country, $0.lit) })
    }

    // MARK: A frame

    func draw(_ time: Double, spin: Spin = Spin(), twinkle: Double = 0, in context: CGContext, size: CGSize) {
        let layout = ReplayLayout(size), finale = time >= story.finale
        let ending = finale ? out(part(time, story.finale, story.finale + 2)) : 0
        var camera = story.camera(at: time), center = layout.globe(finale: ending)
        camera.longitude += spin.longitude
        camera.latitude = min(80, max(-80, camera.latitude + spin.latitude))
        camera.radius *= layout.zoom
        let shake = self.shake(time)
        center.y += shake.y * 0.7

        context.saveGState()
        context.translateBy(x: layout.origin.x, y: layout.origin.y)
        context.scaleBy(x: layout.unit, y: layout.unit)
        let globe = ReplayGlobe(context: context, world: world, center: center, radius: camera.radius,
                                latitude: camera.latitude, longitude: camera.longitude, night: 1)
        globe.background(layout.bounds, twinkle: twinkle)
        globe.surface { country in
            guard let start = lit[country], time >= start, let place = story.place(country) else { return nil }
            return finale ? (place, 1) : (place, out(part(time, start, start + 0.95)))
        }
        routes(globe, time)
        pins(globe, time)
        globe.vignette(layout)
        context.translateBy(x: shake.x, y: shake.y)
        if finale { ended(context, layout, time) } else { running(context, layout, time) }
        stamps(context, layout, time)
        context.restoreGState()
    }

    private func shake(_ time: Double) -> CGPoint {
        guard time < story.finale else { return .zero }
        let stop = story.stop(at: time), since = time - stop.arrives
        var force = since > Self.hit && since < Self.hit + 0.32 ? 9 * (1 - part(since, Self.hit, Self.hit + 0.32)) : 0
        if stop.visit > 1, since > Self.hit + 0.42, since < Self.hit + 0.7 {
            force = max(force, 5 * (1 - part(since, Self.hit + 0.42, Self.hit + 0.7)))
        }
        return CGPoint(x: sin(time * 91) * force * 0.6, y: cos(time * 111) * force)
    }

    /// The globe keeps turning slowly once the story is over.
    func drift(_ time: Double) -> Spin {
        let since = max(0, time - story.finale - 1.6)
        return Spin(longitude: -7 * since * min(1, since))
    }

    /// Seconds from arriving to the stamp landing.
    static let hit = 0.5

    private func routes(_ globe: ReplayGlobe, _ time: Double) {
        let finale = time >= story.finale, resting = CGMutablePath()
        for (index, stop) in story.stops.enumerated() where index > 0 && time >= stop.departs {
            let progress = ReplayStory.ease(part(time, stop.departs, stop.arrives)), live = time < stop.leaves && !finale
            let height = 0.03 + stop.angle / 180 * 0.2, steps = max(8, min(60, Int(stop.angle)))
            var last: CGPoint?
            for step in 0...steps {
                let t = Double(step) / Double(steps) * progress, point = story.route(stop, at: t)
                let (spot, visible) = globe.project(ReplayWorld.vector(point.latitude, point.longitude),
                                                    lift: 1 + height * sin(.pi * t))
                defer { last = visible ? spot : nil }
                guard visible, let last else { continue }
                if live {
                    let alpha = 0.95 * (progress < 1 ? 0.25 + 0.75 * Double(step) / Double(steps) : 1)
                    globe.context.setStrokeColor(Self.glow.copy(alpha: alpha)!)
                    globe.context.setLineWidth(2.3)
                    globe.context.setLineCap(.round)
                    globe.context.move(to: last); globe.context.addLine(to: spot); globe.context.strokePath()
                } else {
                    resting.move(to: last); resting.addLine(to: spot)
                }
            }
            if live, progress < 1, let last { globe.spark(last) }
        }
        globe.context.setStrokeColor(Self.gold.copy(alpha: finale ? 0.8 : 0.34)!)
        globe.context.setLineWidth(1.4)
        globe.context.setLineCap(.round)
        globe.context.addPath(resting)
        globe.context.strokePath()
    }

    private func pins(_ globe: ReplayGlobe, _ time: Double) {
        let finale = time >= story.finale, context = globe.context
        for stamp in story.stamps where time >= stamp.lit {
            guard let place = story.place(stamp.country) else { continue }
            let (spot, visible) = globe.project(ReplayWorld.vector(place.latitude, place.longitude))
            guard visible else { continue }
            let since = time - stamp.lit
            if since < 1.1, !finale {
                for delay in [0, 0.18] {
                    let t = part(since, delay, delay + 0.85)
                    guard t > 0, t < 1 else { continue }
                    let radius = 6 + out(t) * (stamp.pressed ? 60 : 30)
                    context.setStrokeColor(Self.cream.copy(alpha: 1 - t)!)
                    context.setLineWidth(2 * (1 - t) + 0.4)
                    context.strokeEllipse(in: circle(spot, radius))
                }
            }
            let small = finale || !stamp.pressed || story.countries > 30
            let radius = small ? 2.6 : 4.0
            context.setFillColor(Self.clay)
            context.fillEllipse(in: circle(spot, radius + 1.5))
            context.setFillColor(Self.white)
            context.fillEllipse(in: circle(spot, radius * 0.62))
        }
    }

    // MARK: The story

    private func running(_ context: CGContext, _ layout: ReplayLayout, _ time: Double) {
        let stop = story.stop(at: time), position = story.stops.firstIndex { $0.index == stop.index } ?? 0
        let since = time - stop.arrives, stay = stop.leaves - stop.arrives
        let opening = story.cut == .share ? 1 - part(time, story.stops[0].departs - 0.1, story.stops[0].departs + 0.2) : 0

        if story.cut == .full {
            let count = CGFloat(story.stops.count), gap: CGFloat = 4, width = (layout.barHalf * 2 - gap * (count - 1)) / count
            for (index, item) in story.stops.enumerated() {
                let x = layout.story - layout.barHalf + CGFloat(index) * (width + gap)
                bar(context, CGRect(x: x, y: layout.bars, width: width, height: 3), Self.white.copy(alpha: 0.22)!)
                let done = part(time, index == 0 ? 0 : item.departs, item.leaves)
                if done > 0 { bar(context, CGRect(x: x, y: layout.bars, width: max(3, width * done), height: 3), Self.gold) }
            }
        }

        if opening > 0 {
            let rise = out(part(time, 0, 0.5)) * opening
            text(context, story.singleYear.map { "My \($0)" } ?? "My travels", at: CGPoint(x: layout.story, y: layout.year - 4), size: 52, color: Self.white, alpha: rise, tight: -1.6)
            text(context, story.singleYear == nil ? story.years : "in travel", at: CGPoint(x: layout.story, y: layout.year + 40), size: 17, color: Self.gold, alpha: rise, face: .plain)
        }
        // The year turns over halfway through a flight.
        let before = position > 0 ? year(after: story.stops[position - 1]) : year(after: stop), after = year(after: stop)
        let turn = stop.departs + (stop.arrives - stop.departs) * 0.45
        let shift = before == after ? 0 : time < turn ? -part(time, turn - 0.16, turn) : 1 - out(part(time, turn, turn + 0.3))
        if let year = time < turn ? before : after {
            let shown = (story.cut == .full ? part(time, 0, 0.3) : 1 - opening) * (1 - abs(shift))
            text(context, String(year), at: CGPoint(x: layout.story, y: layout.year + shift * 34), size: 74, color: Self.white, alpha: shown, tight: -3)
        }
        mark(context, CGPoint(x: layout.story, y: opening > 0.01 ? layout.mark + 26 * opening : layout.mark), size: 14, alpha: 0.92)

        if !stop.passing.isEmpty, time < stop.arrives {
            let count = story.tripsReached(at: time) - stop.passing.lowerBound
            let shown = part(time, stop.departs, stop.departs + 0.25) * (1 - part(time, stop.arrives - 0.2, stop.arrives))
            if count > 0 {
                text(context, "+\(count) \(count == 1 ? "trip" : "trips") on the way", at: CGPoint(x: layout.story, y: layout.caption + 4),
                     size: 19, color: Self.gold, alpha: shown)
            }
        }

        let gone = part(since, stay - 0.12, stay + 0.18)
        if let photo = photo(stop) {
            let rise = back(part(since, 0.06, 0.42)), left = position.isMultiple(of: 2)
            let alpha = part(since, 0.06, 0.2) * (1 - gone)
            if alpha > 0 {
                snapshot(context, photo, at: CGPoint(x: layout.story + (left ? -8 : 8), y: layout.photo + (1 - rise) * 90 + gone * 30),
                         scale: (0.8 + 0.2 * rise) * (1 - 0.12 * gone), angle: (left ? -4 : 3.5) * rise, alpha: alpha)
            }
        }
        let shown = out(part(since, 0.02, 0.4)) * (1 - part(since, stay - 0.2, stay))
        if shown > 0 {
            let country = names[stop.trip.country] ?? stop.trip.country, city = stop.trip.city.trimmingCharacters(in: .whitespacesAndNewlines)
            let y = layout.caption + (1 - shown) * 14
            text(context, city.isEmpty ? country : city, at: CGPoint(x: layout.story, y: y), size: 37, color: Self.white, alpha: shown,
                 tight: -1, width: layout.half * 2)
            text(context, (city.isEmpty ? [stop.trip.dateLabel] : [country, stop.trip.dateLabel]).joined(separator: " · "),
                 at: CGPoint(x: layout.story, y: y + 32), size: 15.5, color: Self.gold, alpha: shown, face: .plain, width: layout.half * 2)
        }
    }

    private func year(after stop: ReplayStory.Stop) -> Int? {
        story.trips.prefix(stop.index + 1).last { $0.year != nil }?.year
    }

    private func photo(_ stop: ReplayStory.Stop) -> CGImage? { showsPhotos ? art.photos[stop.trip.id] : nil }

    private func ended(_ context: CGContext, _ layout: ReplayLayout, _ time: Double) {
        let shown = out(part(time, story.finale + 0.7, story.finale + 1.4)), drop = (1 - shown) * 16
        guard shown > 0 else { return }
        mark(context, CGPoint(x: layout.story, y: layout.brand + drop), size: 17, alpha: shown)
        let countries = story.countries == 1 ? "1 country" : "\(story.countries) countries"
        text(context, countries, at: CGPoint(x: layout.story, y: layout.title + drop), size: 46, color: Self.white, alpha: shown, tight: -1.6, width: layout.half * 2)
        text(context, story.years, at: CGPoint(x: layout.story, y: layout.title + 36 + drop), size: 15, color: Self.soft, alpha: shown, face: .plain)
        let trips = story.tripCount
        let stats = [(String(trips), trips == 1 ? "trip" : "trips"),
                     (String(story.continents), story.continents == 1 ? "continent" : "continents"),
                     ("\(story.worldShare)%", "of countries")]
        for (index, stat) in stats.enumerated() {
            let x = layout.story + CGFloat(index - 1) * 112
            text(context, stat.0, at: CGPoint(x: x, y: layout.stats - 12 + drop), size: 32, color: Self.white, alpha: shown)
            text(context, stat.1, at: CGPoint(x: x, y: layout.stats + 13 + drop), size: 13, color: Self.soft, alpha: shown, face: .plain)
        }
        guard story.cut == .share else { return }
        // There are no buttons in a video. Ask whoever is watching instead.
        let asked = out(part(time, story.finale + 1.5, story.finale + 2.1))
        text(context, "Where have you been?", at: CGPoint(x: layout.story, y: layout.stats + 78), size: 25, color: Self.gold, alpha: asked, tight: -0.5)
        text(context, "worldniche.app", at: CGPoint(x: layout.story, y: layout.stats + 106), size: 15, color: Self.soft, alpha: asked, face: .plain)
    }

    // MARK: Stamps

    /// Slam next to the photo, rest, fly to the shelf, then fan out at the end.
    private func stamps(_ context: CGContext, _ layout: ReplayLayout, _ time: Double) {
        let finale = time >= story.finale
        let middle = CGFloat(shelf.count - 1) / 2, spacing = min(41, layout.half * 2 / CGFloat(max(1, shelf.count)))
        func rest(_ slot: Int) -> CGPoint { CGPoint(x: layout.story + (CGFloat(slot) - middle) * spacing, y: layout.shelf) }

        for (slot, stamp) in shelf.enumerated() {
            guard let image = art.stamps[stamp.country] else { continue }
            let tilt = Double((slot * 37) % 9) - 4, home = rest(slot)
            if finale {
                let q = CGFloat(slot) - middle, fly = back(part(time, story.finale + 0.35 + Double(slot) * 0.06, story.finale + 1.15 + Double(slot) * 0.06))
                let few = shelf.count < 4, step = few ? 78 : min(38, 300 / CGFloat(max(1, shelf.count))), size = few ? 0.86 : 0.63
                let end = CGPoint(x: layout.story + q * step, y: layout.fan + (few ? 8 : 0) + q * q * (shelf.count > 5 ? 3.2 : 2))
                sprite(context, image, at: mix(home, end, fly), scale: 0.3 + (size - 0.3) * fly, angle: tilt * (1 - fly) + Double(q) * 5 * fly)
                shine(context, at: end, angle: Double(q) * 5, scale: size, progress: part(time, story.finale + 1.3 + Double(slot) * 0.07, story.finale + 2.1 + Double(slot) * 0.07))
                continue
            }
            // It rests here once its first close-up is over. The others simply appear.
            let first = story.stops.first { $0.trip.country == stamp.country && $0.visit == 1 }
            if stamp.pressed, let first {
                if time >= first.leaves + 0.43 { sprite(context, image, at: home, scale: 0.3, angle: tilt) }
            } else if time >= stamp.lit {
                let pop = back(part(time, stamp.lit, stamp.lit + 0.35))
                sprite(context, image, at: home, scale: 0.3 * max(0, pop), angle: tilt, alpha: part(time, stamp.lit, stamp.lit + 0.12))
            }
        }

        // The stamp being pressed stays on top. The one before may still be flying.
        for (position, stop) in story.stops.enumerated() {
            let since = time - stop.arrives, stay = stop.leaves - stop.arrives
            guard since > Self.hit - 0.17, time < stop.leaves + 0.43 + (finale ? 10 : 0), !finale,
                  let image = art.stamps[stop.trip.country] else { continue }
            let left = position.isMultiple(of: 2), press = part(since, Self.hit - 0.17, Self.hit), hasPhoto = photo(stop) != nil
            let start = CGPoint(x: layout.story + (hasPhoto ? (left ? 74 : -74) : 0), y: layout.photo + (hasPhoto ? 36 : 0))
            let size = hasPhoto ? 1.0 : 1.3, tilt = left ? 6.0 : -7.0
            let squash = since > Self.hit ? 1 - 0.07 * sin(.pi * part(since, Self.hit, Self.hit + 0.16)) : 1
            let fly = ReplayStory.ease(part(since, stay - 0.12, stay + 0.43)), slot = slots[stop.trip.country]
            let end = slot.map(rest) ?? CGPoint(x: layout.story, y: layout.shelf)
            var point = mix(start, end, fly)
            point.y -= sin(.pi * fly) * 46
            let scale = (2.9 - 1.9 * press * press) * squash * size * (1 - fly) + 0.3 * fly
            sprite(context, image, at: point, scale: scale, angle: (tilt + 22 * (1 - press)) * (1 - fly), alpha: press)
            shine(context, at: point, angle: tilt, scale: scale, progress: fly > 0 ? 1 : part(since, Self.hit + 0.12, Self.hit + 0.85))
            if stop.visit > 1 {
                let mark = part(since, Self.hit + 0.3, Self.hit + 0.42)
                if mark > 0 { postmark(context, stop.visit, at: point, scale: scale * (2.2 - 1.2 * mark), alpha: mark * 0.92 * (1 - fly)) }
            }
        }
    }

    static let stampSize = CGSize(width: 129, height: 150)

    private func sprite(_ context: CGContext, _ image: CGImage, at point: CGPoint, scale: Double, angle: Double, alpha: Double = 1) {
        guard alpha > 0, scale > 0 else { return }
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.rotate(by: angle * .pi / 180)
        context.scaleBy(x: scale * 0.87, y: -scale * 0.87)
        context.setAlpha(min(1, alpha))
        context.draw(image, in: CGRect(x: -Self.stampSize.width / 2, y: -Self.stampSize.height / 2,
                                       width: Self.stampSize.width, height: Self.stampSize.height))
        context.restoreGState()
    }

    /// A line of light across the paper.
    private func shine(_ context: CGContext, at point: CGPoint, angle: Double, scale: Double, progress: Double) {
        guard progress > 0, progress < 1 else { return }
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.rotate(by: angle * .pi / 180)
        context.scaleBy(x: scale * 0.87, y: scale * 0.87)
        context.clip(to: CGRect(x: -51, y: -61, width: 102, height: 122))
        let x = -130 + 260 * progress
        context.drawLinearGradient(gradient([(0, Self.white.copy(alpha: 0)!), (0.5, Self.white.copy(alpha: 0.55)!), (1, Self.white.copy(alpha: 0)!)]),
                                   start: CGPoint(x: x - 24, y: -7), end: CGPoint(x: x + 24, y: 7), options: [])
        context.restoreGState()
    }

    private func postmark(_ context: CGContext, _ visit: Int, at point: CGPoint, scale: Double, alpha: Double) {
        guard alpha > 0 else { return }
        context.saveGState()
        context.translateBy(x: point.x + 14 * scale, y: point.y + 14 * scale)
        context.rotate(by: -14 * .pi / 180)
        context.scaleBy(x: scale, y: scale)
        context.setStrokeColor(Self.red.copy(alpha: alpha)!)
        context.setLineWidth(2.6)
        context.strokeEllipse(in: circle(.zero, 38))
        context.setLineWidth(1.3)
        context.strokeEllipse(in: circle(.zero, 31))
        let end = (11...13).contains(visit % 100) ? "TH" : [1: "ST", 2: "ND", 3: "RD"][visit % 10] ?? "TH"
        text(context, "\(visit)\(end)", at: CGPoint(x: 0, y: -7), size: 17, color: Self.red, alpha: alpha, face: .mono, width: 50)
        text(context, "VISIT", at: CGPoint(x: 0, y: 11), size: 13, color: Self.red, alpha: alpha, face: .mono, width: 50)
        context.restoreGState()
    }

    private func snapshot(_ context: CGContext, _ image: CGImage, at point: CGPoint, scale: Double, angle: Double, alpha: Double) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.rotate(by: angle * .pi / 180)
        context.scaleBy(x: scale, y: scale)
        context.setAlpha(alpha)
        Self.framed(context, image, CGSize(width: 204, height: 160), border: 7)
        context.restoreGState()
    }

    static func framed(_ context: CGContext, _ image: CGImage, _ size: CGSize, border: CGFloat) {
        let frame = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        for spread in 1...4 {
            context.setFillColor(CGColor(gray: 0, alpha: 0.075))
            let edge = frame.offsetBy(dx: 0, dy: 5).insetBy(dx: -CGFloat(spread) * 2.2, dy: -CGFloat(spread) * 2.2)
            context.addPath(CGPath(roundedRect: edge, cornerWidth: 9, cornerHeight: 9, transform: nil))
            context.fillPath()
        }
        context.setFillColor(paper)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: 5, cornerHeight: 5, transform: nil))
        context.fillPath()
        let inside = frame.insetBy(dx: border, dy: border)
        context.saveGState()
        context.clip(to: inside)
        let fill = max(inside.width / CGFloat(image.width), inside.height / CGFloat(image.height))
        let width = CGFloat(image.width) * fill, height = CGFloat(image.height) * fill
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        context.restoreGState()
    }

    // MARK: Words

    private func mark(_ context: CGContext, _ point: CGPoint, size: CGFloat, alpha: Double) {
        guard alpha > 0 else { return }
        let line = Self.line("WorldNiche", size: size, color: Self.gold.copy(alpha: alpha)!, face: .bold)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil), logo = size * 1.9, total = width + logo + size * 0.3
        if let image = art.logo {
            context.saveGState()
            context.translateBy(x: point.x - total / 2 + logo / 2, y: point.y)
            context.scaleBy(x: 1, y: -1)
            context.setAlpha(alpha)
            context.draw(image, in: CGRect(x: -logo / 2, y: -logo / 2, width: logo, height: logo))
            context.restoreGState()
        }
        Self.write(context, line, center: CGPoint(x: point.x + total / 2 - width / 2, y: point.y), size: size, scale: 1)
    }

    enum Face { case serif, bold, plain, mono }

    static func line(_ string: String, size: CGFloat, color: CGColor, face: Face, tight: CGFloat = 0) -> CTLine {
        var descriptor = UIFont.systemFont(ofSize: size, weight: face == .bold ? .semibold : face == .mono ? .bold : .regular).fontDescriptor
        if face != .plain { descriptor = descriptor.withDesign(face == .mono ? .monospaced : .serif) ?? descriptor }
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
            .font: UIFont(descriptor: descriptor, size: size), .kern: tight,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]))
    }

    static func write(_ context: CGContext, _ line: CTLine, center: CGPoint, size: CGFloat, scale: CGFloat) {
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: scale, y: -scale)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -width / 2, y: -size * 0.35)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private func text(_ context: CGContext, _ string: String, at point: CGPoint, size: CGFloat, color: CGColor, alpha: Double,
                      tight: CGFloat = 0, face: Face = .serif, width: CGFloat = 360) {
        Self.text(context, string, at: point, size: size, color: color, alpha: alpha, tight: tight, face: face, width: width)
    }

    static func text(_ context: CGContext, _ string: String, at point: CGPoint, size: CGFloat, color: CGColor, alpha: Double,
                     tight: CGFloat = 0, face: Face = .serif, width: CGFloat = 360) {
        guard alpha > 0.004, !string.isEmpty else { return }
        var line = line(string, size: size, color: color.copy(alpha: color.alpha * min(1, alpha))!, face: face, tight: tight)
        var natural = CTLineGetTypographicBounds(line, nil, nil, nil)
        // Shrink to half at most, then cut. Smaller than that nobody can read it.
        if natural > width * 2, let cut = CTLineCreateTruncatedLine(line, width * 2, .end, Self.line("…", size: size, color: color.copy(alpha: color.alpha * min(1, alpha))!, face: face, tight: tight)) {
            line = cut
            natural = CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        write(context, line, center: point, size: size, scale: min(1, width / max(1, natural)))
    }

    private func bar(_ context: CGContext, _ rect: CGRect, _ color: CGColor) {
        context.setFillColor(color)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        context.fillPath()
    }
}

// MARK: The opening

extension ReplayPainter {
    /// Photos fall into a globe that turns from day to night while the library
    /// is read. Everything but the counter depends only on the time.
    nonisolated static func building(_ time: Double, from longitude: Double, world: ReplayWorld, falling: [CGImage],
                         title: String, detail: String, in context: CGContext, size: CGSize) {
        let layout = ReplayLayout(size), night = ReplayStory.ease(part(time, 0, 0.9)), settle = ReplayStory.ease(part(time, 0, 2.6))
        let from = start(layout), to = layout.globe(finale: 0)
        let turn = Self.longitude(at: time, from: longitude)
        context.saveGState()
        context.translateBy(x: layout.origin.x, y: layout.origin.y)
        context.scaleBy(x: layout.unit, y: layout.unit)
        let center = mix(from, to, settle), pulse = 1 + 0.012 * sin(time * 5) * settle
        let globe = ReplayGlobe(context: context, world: world, center: center, radius: (158 + 14 * settle) * pulse * layout.zoom,
                                latitude: 16 - 15 * settle, longitude: turn, night: night)
        globe.background(layout.bounds, twinkle: time)
        globe.surface { _ in nil }
        if !falling.isEmpty, time > 0.25 {
            // Each one repeats for as long as the search takes.
            for index in 0..<22 {
                let offset = Double((index * 53) % 97) / 97 * 2.2, life = 1.15, clock = time - 0.25 - offset
                guard clock > 0 else { continue }
                let t = clock.truncatingRemainder(dividingBy: 2.2) / life
                guard t < 1 else { continue }
                let e = t * t * (1.6 - 0.6 * t), distance = ReplayStory.mix(430, 18, e)
                let angle = Double(index) * 2.39996 + e * 2.3
                let point = CGPoint(x: center.x + cos(angle) * distance * 0.8, y: center.y + sin(angle) * distance)
                // Leave room for the words.
                let clear = abs(point.y - layout.caption) < 74 && abs(point.x - layout.story) < 150 ? 0.0 : 1.0
                let scale = (0.75 + Double(index % 5) * 0.13) * ReplayStory.mix(1.25, 0.16, e)
                context.saveGState()
                context.translateBy(x: point.x, y: point.y)
                context.rotate(by: (Double(index % 7) * 8 - 24 + e * 90) * .pi / 180)
                context.scaleBy(x: scale, y: scale)
                context.setAlpha(min(1, t * 6, (1 - t) * 7) * clear)
                framed(context, falling[index % falling.count], CGSize(width: 60, height: 60), border: 3)
                context.restoreGState()
            }
        }
        globe.vignette(layout)
        let shown = part(time, 0.45, 0.8)
        text(context, title, at: CGPoint(x: layout.story, y: layout.caption - 28), size: 44, color: white, alpha: shown, tight: -1.4, width: layout.half * 2)
        text(context, detail, at: CGPoint(x: layout.story, y: layout.caption + 10), size: 15.5, color: soft, alpha: shown, face: .plain, width: layout.half * 2)
        context.restoreGState()
    }

    /// Where the globe has turned to, so the first flight can leave from there.
    nonisolated static func longitude(at time: Double, from start: Double) -> Double {
        start - 34 * time - 40 * ReplayStory.ease(part(time, 0, 2.6))
    }

    private nonisolated static func start(_ layout: ReplayLayout) -> CGPoint {
        layout.wide ? CGPoint(x: 232, y: 300) : CGPoint(x: 196.5, y: 432)
    }

    /// The light globe behind the invitation to watch.
    nonisolated static func welcome(_ longitude: Double, world: ReplayWorld, dark: Bool, in context: CGContext, size: CGSize) {
        let layout = ReplayLayout(size)
        context.saveGState()
        context.translateBy(x: layout.origin.x, y: layout.origin.y)
        context.scaleBy(x: layout.unit, y: layout.unit)
        ReplayGlobe(context: context, world: world, center: start(layout), radius: 158 * layout.zoom, latitude: 16, longitude: longitude, night: dark ? 0.75 : 0)
            .surface { _ in nil }
        context.restoreGState()
    }
}

// MARK: The globe

nonisolated struct ReplayGlobe {
    let context: CGContext
    let world: ReplayWorld
    let center: CGPoint
    let radius: Double
    let latitude: Double
    let longitude: Double
    /// 0 is the paper welcome, 1 the replay.
    let night: Double

    private var turn: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        let a = Float(latitude * .pi / 180), o = Float(longitude.truncatingRemainder(dividingBy: 360) * .pi / 180)
        return (SIMD3(cos(o), 0, -sin(o)), SIMD3(-sin(a) * sin(o), cos(a), -sin(a) * cos(o)), SIMD3(cos(a) * sin(o), sin(a), cos(a) * cos(o)))
    }

    /// A lifted point stays visible past the edge until the globe hides it.
    func project(_ point: SIMD3<Float>, lift: Double = 1) -> (CGPoint, Bool) {
        let (x, y, z) = turn
        let a = Double(simd_dot(x, point)) * lift * radius, b = Double(simd_dot(y, point)) * lift * radius
        return (CGPoint(x: center.x + a, y: center.y - b), simd_dot(z, point) > 0.02 || hypot(a, b) > radius)
    }

    func background(_ rect: CGRect, twinkle: Double) {
        let inner = blend(0xf8f6ef, 0x1a4337, night), outer = blend(0xf6f4ec, 0x081a14, night)
        context.saveGState()
        context.clip(to: rect)
        context.drawRadialGradient(gradient([(0, inner), (1, outer)]), startCenter: center, startRadius: 60, endCenter: center,
                                   endRadius: 620, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        if night > 0 {
            var seed: UInt64 = 7
            func random() -> Double {
                seed = (seed * 16807) % 2147483647
                return Double(seed) / 2147483647
            }
            for _ in 0..<110 {
                let place = random(), height = random(), size = random(), depth = random(), span = rect.width + 60
                var x = (place * span + longitude * 1.1 * (0.5 + depth)).truncatingRemainder(dividingBy: span)
                if x < 0 { x += span }
                let alpha = night * (0.25 + 0.6 * abs(sin(depth * 9 + twinkle / 1.5 * (0.4 + depth))))
                context.setFillColor(CGColor(srgbRed: 0.91, green: 0.95, blue: 0.86, alpha: alpha))
                context.fillEllipse(in: circle(CGPoint(x: rect.minX + x - 30, y: rect.minY + height * rect.height), 0.35 + size * 1.1))
            }
            let halo = CGColor(srgbRed: 0.66, green: 0.88, blue: 0.72, alpha: 0.42 * night)
            context.drawRadialGradient(gradient([(0, halo), (1, halo.copy(alpha: 0)!)]), startCenter: center, startRadius: radius * 0.97,
                                       endCenter: center, endRadius: radius * 1.2, options: [])
        }
        context.restoreGState()
    }

    /// Draw every country. `light` says how far the gold has spread from a pin.
    func surface(_ light: (String) -> (ReplayPlace, Double)?) {
        let disk = circle(center, radius), (ax, ay, az) = turn, r = Float(radius), cx = Float(center.x), cy = Float(center.y)
        context.saveGState()
        context.addEllipse(in: disk)
        context.clip()
        context.drawRadialGradient(gradient([(0, blend(0xbdd6bd, 0x215548, night)), (1, blend(0xa5c4aa, 0x0d2c24, night))]),
                                   startCenter: CGPoint(x: center.x - radius * 0.35, y: center.y - radius * 0.4), startRadius: radius * 0.1,
                                   endCenter: center, endRadius: radius, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        var plain = [CGPath](), borders = [CGPath]()
        var glowing = [(CGPath, ReplayPlace, Double)]()
        let view = context.boundingBoxOfClipPath
        for item in world.lands {
            let lit = light(item.country), path = CGMutablePath(), border = CGMutablePath()
            for ring in item.rings {
                // Skip shapes that are entirely behind the globe.
                let facing = simd_dot(az, ring.center)
                if facing * ring.reach.x + sqrt(max(0, 1 - facing * facing)) * ring.reach.y < 0, facing < ring.reach.x { continue }
                var last = CGPoint.zero, lastVisible = false, shape = [CGPoint]()
                shape.reserveCapacity(ring.points.count)
                var edges = [CGPoint]()
                for (index, point) in ring.points.enumerated() {
                    var x = simd_dot(ax, point), y = simd_dot(ay, point)
                    let visible = simd_dot(az, point) > 0
                    if !visible {
                        // Press hidden points against the edge.
                        let length = max(1e-6, sqrt(x * x + y * y))
                        x /= length; y /= length
                    }
                    let spot = CGPoint(x: CGFloat(cx + x * r), y: CGFloat(cy - y * r))
                    shape.append(spot)
                    if index > 0, visible, lastVisible, ring.drawn[index] { edges.append(last); edges.append(spot) }
                    last = spot; lastVisible = visible
                }
                path.addLines(between: shape)
                path.closeSubpath()
                for index in stride(from: 0, to: edges.count, by: 2) {
                    if index == 0 || edges[index] != edges[index - 1] { border.move(to: edges[index]) }
                    border.addLine(to: edges[index + 1])
                }
            }
            guard !path.isEmpty, path.boundingBox.intersects(view) else { continue }
            borders.append(border)
            if let lit { glowing.append((path, lit.0, lit.1)) } else { plain.append(path) }
        }
        let base = blend(0xeceecd, 0x3b7261, night)
        context.setFillColor(base)
        for path in plain { context.addPath(path); context.fillPath() }
        for (path, place, progress) in glowing {
            if progress >= 1 {
                context.setFillColor(ReplayPainter.gold)
                context.addPath(path); context.fillPath(using: .evenOdd)
                continue
            }
            context.setFillColor(base)
            context.addPath(path); context.fillPath(using: .evenOdd)
            let (spot, _) = project(ReplayWorld.vector(place.latitude, place.longitude))
            context.saveGState()
            context.addPath(path); context.clip(using: .evenOdd)
            context.setFillColor(ReplayPainter.gold)
            context.fillEllipse(in: circle(spot, progress * radius * 0.95))
            context.restoreGState()
        }
        context.setLineWidth(0.7)
        context.setStrokeColor(night > 0.5 ? CGColor(srgbRed: 0.04, green: 0.13, blue: 0.11, alpha: 0.6)
                                           : CGColor(srgbRed: 0.36, green: 0.53, blue: 0.42, alpha: 0.7))
        // One country at a time. A single path this long takes far longer to stroke.
        for border in borders { context.addPath(border); context.strokePath() }
        context.drawRadialGradient(gradient([(0, CGColor(srgbRed: 1, green: 1, blue: 0.92, alpha: 0.13)), (0.6, CGColor(gray: 0, alpha: 0)),
                                             (1, CGColor(srgbRed: 0.02, green: 0.09, blue: 0.07, alpha: 0.24 + 0.28 * night))]),
                                   startCenter: CGPoint(x: center.x - radius * 0.4, y: center.y - radius * 0.45), startRadius: radius * 0.3,
                                   endCenter: center, endRadius: radius * 1.02, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    func spark(_ point: CGPoint) {
        context.drawRadialGradient(gradient([(0, CGColor(srgbRed: 1, green: 0.94, blue: 0.78, alpha: 1)), (0.22, CGColor(srgbRed: 1, green: 0.84, blue: 0.5, alpha: 0.75)),
                                             (1, CGColor(srgbRed: 1, green: 0.78, blue: 0.43, alpha: 0))]),
                                   startCenter: point, startRadius: 0, endCenter: point, endRadius: 20, options: [])
    }

    /// Darken the parts of the page that carry words.
    func vignette(_ layout: ReplayLayout) {
        guard night > 0 else { return }
        let rect = layout.bounds
        func shade(_ alpha: Double) -> CGColor { CGColor(srgbRed: 0.03, green: 0.09, blue: 0.07, alpha: alpha * night) }
        func band(_ stops: [(CGFloat, CGColor)], _ start: CGPoint, _ end: CGPoint) {
            context.drawLinearGradient(gradient(stops), start: start, end: end, options: [.drawsAfterEndLocation])
        }
        if layout.wide {
            band([(0, shade(0)), (0.5, shade(0.86)), (1, shade(0.94))], CGPoint(x: 340, y: 0), CGPoint(x: 560, y: 0))
        } else {
            context.saveGState()
            context.clip(to: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 272 - rect.minY))
            // The year and the logo have to read over a country that is already gold.
            band([(0, shade(0.9)), (0.58, shade(0.68)), (0.8, shade(0.26)), (1, shade(0))], CGPoint(x: 0, y: min(0, rect.minY)), CGPoint(x: 0, y: 272))
            context.restoreGState()
            context.saveGState()
            context.clip(to: CGRect(x: rect.minX, y: 470, width: rect.width, height: rect.maxY - 470))
            band([(0, shade(0)), (0.55, shade(0.86)), (1, shade(0.96))], CGPoint(x: 0, y: 470), CGPoint(x: 0, y: 852))
            context.restoreGState()
        }
    }
}

// MARK: Small parts

private nonisolated func part(_ t: Double, _ a: Double, _ b: Double) -> Double { ReplayStory.part(t, a, b) }
private nonisolated func out(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
private nonisolated func back(_ t: Double) -> Double { 1 + 2.4 * pow(t - 1, 3) + 1.4 * pow(t - 1, 2) }
private nonisolated func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
private nonisolated func circle(_ center: CGPoint, _ radius: Double) -> CGRect {
    CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
}
private nonisolated func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
}
private nonisolated func blend(_ a: Int, _ b: Int, _ t: Double) -> CGColor {
    func channel(_ shift: Int) -> Double { ReplayStory.mix(Double(a >> shift & 255), Double(b >> shift & 255), t) / 255 }
    return CGColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
}
private nonisolated func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

extension ReplayPainter {
    nonisolated static let gold = color(0xfacf80), glow = color(0xffe3a8), cream = color(0xfff4d6), clay = color(0xa74d2d)
    nonisolated static let white = color(0xffffff), paper = color(0xfffdf6), red = color(0xa7301f), dark = color(0x081a14)
    nonisolated static let soft = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.72)
}
