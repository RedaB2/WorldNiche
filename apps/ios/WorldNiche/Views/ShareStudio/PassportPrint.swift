import SwiftUI

extension PassportSnapshot {
    var print: PassportPrint? {
        guard let selection else { return nil }
        return PassportPrint(countries: selection, count: selection.count, design: design, palette: palette, format: format)
    }
}

/// Only the countries and statistics actually chosen for this print reach the renderer.
/// Keep the local proof and the exported file on the same coordinate system.
struct PassportPrint: Equatable {
    let countries: [Country]
    let count: Int
    var visits: Int?
    var period: String?
    var design: PassportDesign
    let palette: StudioPalette
    let format: StudioFormat

    var summary: String {
        [count == 1 ? "1 country" : "\(count) countries",
         visits.map { $0 == 1 ? "1 visit" : "\($0) visits" }, period]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var description: String {
        ([summary] + countries.map(\.name)).joined(separator: ", ")
    }

    @MainActor func image(scale: CGFloat = 3) -> UIImage {
        let renderer = UIGraphicsImageRendererFormat()
        renderer.scale = scale
        renderer.opaque = true
        renderer.preferredRange = .standard
        let size = CGSize(width: 480, height: 480 / format.ratio)
        return UIGraphicsImageRenderer(size: size, format: renderer).image {
            Engraver(context: $0.cgContext, card: self, height: size.height).draw()
        }
    }
}

@MainActor private struct Engraver {
    let context: CGContext
    let card: PassportPrint
    let height: CGFloat
    private var ground: UIColor { UIColor(card.palette.ground) }
    private var ink: UIColor { UIColor(card.palette.ink) }
    private var gold: UIColor { UIColor(card.palette.accent) }
    private var sage: UIColor { UIColor(card.palette.muted) }
    private var sheet: CGRect { CGRect(x: 0, y: 0, width: 480, height: height) }
    private var story: Bool { card.format == .story }
    private var square: Bool { card.format == .square }
    private var codes: String {
        guard !card.countries.isEmpty else { return "WORLDNICHE" }
        let limit = card.count > 6 ? 5 : 6
        let codes = card.countries.prefix(limit).map(\.id).joined(separator: " · ")
        return card.count > limit ? codes + "  +\(card.count - limit)" : codes
    }

    func draw() {
        ground.setFill()
        context.fill(sheet)
        if card.design == .poster {
            landscape()
        } else {
            // Fine engraved lines follow the edges of the sheet.
            for i in 0..<40 {
                let d = CGFloat(i) * 6
                let line = UIBezierPath()
                line.move(to: CGPoint(x: 0, y: 6 + d))
                line.addQuadCurve(to: CGPoint(x: 480, y: 3 + d * 0.8),
                                  controlPoint: CGPoint(x: 180, y: 210 - d * 0.5))
                stroke(line, ink.withAlphaComponent(0.054), 0.6)
                line.apply(CGAffineTransform(translationX: 480, y: height).scaledBy(x: -1, y: -1))
                stroke(line, ink.withAlphaComponent(0.054), 0.6)
            }
        }
        let foil = card.design == .poster ? UIColor(studio: 0xffe6af) : gold
        for margin: CGFloat in [12, 16] {
            stroke(UIBezierPath(roundedRect: sheet.insetBy(dx: margin, dy: margin), cornerRadius: 24 - margin),
                   foil.withAlphaComponent(0.76), margin == 12 ? 1.2 : 0.6)
        }
        for x: CGFloat in [28, 452] {
            for y in [CGFloat(28), height - 28] { star(x, y, 7, foil) }
        }
        brand(story ? 84 : 48)
        switch card.design {
        case .atlas: atlas()
        case .stamps: stamps()
        case .poster: poster()
        }
    }

    private func brand(_ y: CGFloat) {
        let mark = UIImage(named: "AppLogo")?.withTintColor(ink, renderingMode: .alwaysOriginal)
        mark?.draw(in: CGRect(x: 157, y: y - 16, width: 32, height: 32))
        type("WorldNiche", 256, y, 23, ink, width: 134)
    }

    private func atlas() {
        let mid = height * 0.495
        type("My Passport", 240, story ? 163 : square ? 100 : 119, square ? 49 : 58, ink)
        let y = mid - 87
        if !square {
            ornament(story ? 233 : 171)
        }
        context.saveGState()
        context.translateBy(x: 36, y: y)
        context.scaleBy(x: 408 / 360, y: 184 / 157)
        let selected = Set(card.countries.map(\.id))
        stroke(Self.graticule, sage.withAlphaComponent(0.45), 0.48)
        for (id, path) in Self.countries {
            (selected.contains(id) ? gold : sage.withAlphaComponent(0.74)).setFill()
            path.fill()
            stroke(path, ground.withAlphaComponent(0.76), 0.4)
        }
        for country in card.countries {
            let point = Self.project(CGPoint(x: country.longitude, y: country.latitude))
            let radius: CGFloat = selected.count > 24 ? 1.8 : 3.4
            let dot = UIBezierPath(ovalIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                   width: 2 * radius, height: 2 * radius))
            ink.setFill()
            dot.fill()
            stroke(dot, ground, 1.2)
        }
        context.restoreGState()
        compass(71, y + 142)
        let footer = height - (story ? 134 : 79)
        type(codes, 240, (y + 185 + footer - 33) / 2, 16, gold, width: 382, tracking: 1.6)
        if let visits = card.visits {
            statistic(card.count, card.count == 1 ? "COUNTRY" : "COUNTRIES", 154, footer)
            statistic(visits, visits == 1 ? "VISIT" : "VISITS", 326, footer)
            rule(240, footer - 19, 240, footer + 23, gold.withAlphaComponent(0.5))
        } else {
            statistic(card.count, card.count == 1 ? "COUNTRY" : "COUNTRIES", 240, footer)
        }
        if let period = card.period {
            type(period.uppercased(), 240, height - (story ? 58 : 32), 11, gold, tracking: 2.5)
        }
    }

    private func statistic(_ number: Int, _ label: String, _ x: CGFloat, _ y: CGFloat) {
        type(String(number), x, y - 11, 47, ink, width: 150)
        type(label, x, y + 20, 11, ink, tracking: 2.1)
    }

    private func stamps() {
        let top: CGFloat = story ? 212 : square ? 133 : 155
        let bottom = height - (story ? 154 : 92)
        type("Stamp book", 240, top - (story ? 61 : 43), square ? 45 : 54, ink)
        let items = Array(card.countries.prefix(12))
        let count = items.isEmpty ? min(card.count, 6) : items.count
        let columns = count <= 2 ? count : count <= 4 ? 2 : count <= 9 ? 3 : 4
        guard columns > 0 else { return }
        let rows = (count + columns - 1) / columns
        let unit = min(408 / CGFloat(columns), (bottom - top) / (CGFloat(rows) * 1.14), 246)
        for i in 0..<count {
            let row = i / columns
            let inRow = min(count - row * columns, columns)
            let x = 240 + (CGFloat(i % columns) - CGFloat(inRow - 1) / 2) * unit
            let y = (top + bottom) / 2 + (CGFloat(row) - CGFloat(rows - 1) / 2) * unit * 1.14
            StampBookArtwork.draw(items.isEmpty ? nil : items[i], index: i, in: context,
                                  center: CGPoint(x: x, y: y), unit: unit, ground: ground)
        }
        if card.count > count {
            type("+ \(card.count - count) MORE", 240, bottom + 10, 12, ink, tracking: 2)
        }
        ornament(height - (story ? 115 : 64))
        type(card.summary.uppercased(), 240, height - (story ? 71 : 40), 13, ink, width: 392, tracking: 1.1)
    }

    // Round the meridians while preserving country boundaries and the exact pin projection.
    private static func project(_ p: CGPoint) -> CGPoint {
        CGPoint(x: 180 + p.x * (0.78 + 0.22 * cos(p.y * .pi / 95)), y: 86 - p.y)
    }
    private static let countries: [(String, UIBezierPath)] = GlobeAtlas.shared.regions.compactMap { region in
        guard region.iso != "AQ" else { return nil }
        let path = UIBezierPath()
        path.usesEvenOddFillRule = true
        for ring in region.rings.joined() {
            guard let first = ring.first else { continue }
            path.move(to: project(first))
            for point in ring.dropFirst() { path.addLine(to: project(point)) }
            path.close()
        }
        return (region.iso, path)
    }

    private static let graticule: UIBezierPath = {
        let path = UIBezierPath()
        for lon in stride(from: -180, through: 180, by: 30) {
            path.move(to: project(CGPoint(x: lon, y: -60)))
            for lat in stride(from: -59, through: 85, by: 2) {
                path.addLine(to: project(CGPoint(x: lon, y: lat)))
            }
        }
        for lat in stride(from: -60, through: 85, by: 29) {
            path.move(to: project(CGPoint(x: -180, y: lat)))
            path.addLine(to: project(CGPoint(x: 180, y: lat)))
        }
        return path
    }()

    private func poster() {
        let y = height * 0.315
        type(String(card.count), 240, y - 8, min(height * 0.305, 218), ink, width: 374)
        type(card.count == 1 ? "COUNTRY" : "COUNTRIES", 240, y + min(86, height * 0.14), 17, ink, tracking: 5)
        let paper = UIColor(studio: 0xfff1d5)
        let info = [card.visits.map { $0 == 1 ? "1 visit" : "\($0) visits" }, card.period]
            .compactMap { $0 }.joined(separator: " · ")
        type(codes, 240, height - (info.isEmpty ? 53 : 75), 16, paper, width: 380, tracking: 2)
        type(info.uppercased(), 240, height - 44, 12, paper, tracking: 2)
    }

    private func landscape() {
        let sun = CGPoint(x: 305, y: height * 0.67)
        for i in 0..<110 {
            let angle = 2 * CGFloat.pi * CGFloat(i) / 110
            let length: CGFloat = i.isMultiple(of: 3) ? 194 : 135
            rule(sun.x, sun.y, sun.x + length * cos(angle), sun.y + length * sin(angle),
                 gold.withAlphaComponent(0.17))
        }
        let radius = min(76, height * 0.12)
        gold.setFill()
        context.fillEllipse(in: CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2))
        for i in 0..<3 {
            let bird = UIBezierPath()
            let x: CGFloat = [113, 157, 185][i], y = height * [0.57, 0.53, 0.56][i]
            let w: CGFloat = [21, 16, 11][i]
            bird.move(to: CGPoint(x: x - w, y: y - w * 0.37))
            bird.addQuadCurve(to: CGPoint(x: x, y: y), controlPoint: CGPoint(x: x - 4, y: y - w * 0.31))
            bird.addQuadCurve(to: CGPoint(x: x + w, y: y - w * 0.6), controlPoint: CGPoint(x: x + 7, y: y - 8))
            stroke(bird, ink, 2.6)
        }
        let ridges: [[CGFloat]] = [
            [0.62,0.58,0.64,0.66,0.615,0.67,0.70,0.68,0.72,0.67,0.64,0.60,0.57],
            [0.68,0.645,0.68,0.72,0.74,0.72,0.75,0.78,0.72,0.70,0.65,0.66,0.61],
            [0.70,0.725,0.71,0.76,0.745,0.77,0.78,0.79,0.76,0.74,0.725,0.695,0.68],
            [0.85,0.84,0.80,0.79,0.82,0.80,0.785,0.78,0.795,0.77,0.76,0.74,0.72],
            [0.76,0.78,0.81,0.82,0.835,0.844,0.83,0.825,0.83,0.81,0.80,0.78,0.77]
        ]
        let pigments = card.palette == .dusk ? [0xe59c81, 0xb16e69, 0x645678, 0x384567, 0x162340]
                                             : [0xeab570, 0xc46f4c, 0x688775, 0x2c6159, 0x0a302e]
        for (layer, points) in ridges.enumerated() {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: height))
            for (index, y) in points.enumerated() {
                path.addLine(to: CGPoint(x: CGFloat(index) * 40, y: y * height))
            }
            path.addLine(to: CGPoint(x: 480, y: height))
            path.close()
            UIColor(studio: pigments[layer]).setFill()
            path.fill()
            if layer == 4 {
                for i in 0..<60 {
                    let x = CGFloat(i * 8)
                    let tree = CGFloat(17 + (i * 31 % 46)) * (0.35 + abs(x - 240) / 254)
                    let y = height * points[i / 5] + 9
                    for k in 0..<3 {
                        let top = y - tree + CGFloat(k) * tree * 0.22
                        let width = tree * (0.11 + 0.025 * CGFloat(k))
                        let branch = UIBezierPath()
                        branch.move(to: CGPoint(x: x, y: top))
                        branch.addLine(to: CGPoint(x: x - width, y: top + 0.54 * tree))
                        branch.addLine(to: CGPoint(x: x + width, y: top + 0.54 * tree))
                        branch.fill()
                    }
                }
            }
        }
    }

    private func ornament(_ y: CGFloat) {
        for x: CGFloat in [75, 342] { rule(x, y, x + 63, y, gold) }
        for i in -2...2 { star(240 + CGFloat(i) * 27, y, i == 0 ? 9 : 4, gold) }
    }

    private func compass(_ x: CGFloat, _ y: CGFloat) {
        stroke(UIBezierPath(ovalIn: CGRect(x: x - 14, y: y - 14, width: 28, height: 28)), gold)
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.rotate(by: .pi / 4)
        star(0, 0, 16, sage)
        context.restoreGState()
        star(x, y, 21, gold)
        star(x, y, 7, ground)
        type("N", x, y - 29, 10, ink, tracking: 0)
    }
}

/// The print and the live grid share the same paper, ink and country outlines.
/// Only the print can request anonymous, numbered stamps.
struct StampBookArtwork: View {
    let country: Country
    let index: Int
    var ground: Color = Palette.paper

    var body: some View {
        Canvas { graphics, size in
            graphics.withCGContext { context in
                UIGraphicsPushContext(context)
                defer { UIGraphicsPopContext() }
                Self.draw(country, index: index, in: context, center: CGPoint(x: size.width / 2, y: size.height / 2),
                          unit: size.width, ground: UIColor(ground), wrapName: true)
            }
        }
        .aspectRatio(129.0 / 150, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// A stamp to move around on its own, with real holes along its edge.
    @MainActor static func sprite(_ country: Country, index: Int, scale: CGFloat) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        let size = CGSize(width: 129, height: 150)
        return UIGraphicsImageRenderer(size: size, format: format).image {
            draw(country, index: index, in: $0.cgContext, center: CGPoint(x: size.width / 2, y: size.height / 2),
                 unit: size.width, ground: nil, wrapName: true)
        }.cgImage
    }

    private static let styles: [(paper: Int, ink: Int, angle: CGFloat)] = [
        (0xFFE4BF, 0x9b4633, -0.076), (0xDCEDD8, 0x285b55, 0.036),
        (0xD4E6EF, 0x395479, -0.028), (0xFEE7AC, 0x885123, 0.055),
        (0xF6D3C5, 0x7b3654, -0.047), (0xC8E6DC, 0x116974, 0.084)
    ]

    static func style(_ index: Int) -> Int { index % styles.count }

    /// For a stamp on a peg, which leans on its own.
    static func straight(_ country: Country, index: Int, in context: CGContext, unit: CGFloat, ground: UIColor) {
        draw(country, index: index, in: context, center: CGPoint(x: unit / 2, y: unit * 75 / 129), unit: unit,
             ground: ground, wrapName: true, tilted: false)
    }

    fileprivate static func draw(_ country: Country?, index: Int, in context: CGContext, center: CGPoint, unit: CGFloat,
                                 ground: UIColor?, wrapName: Bool = false, tilted: Bool = true) {
        let style = styles[index % styles.count]
        let paper = UIColor(studio: style.paper)
        let color = UIColor(studio: style.ink)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: center.x, y: center.y)
        if tilted { context.rotate(by: style.angle) }
        context.scaleBy(x: unit / 129, y: unit / 129)
        let frame = CGRect(x: -54, y: -64, width: 108, height: 128)
        paper.setFill()
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 3), blur: 7, color: UIColor.black.withAlphaComponent(0.25).cgColor)
        context.fill(frame)
        context.restoreGState()
        context.saveGState()
        context.clip(to: frame)
        let edge = UIBezierPath(rect: frame)
        context.setLineDash(phase: 0, lengths: [0.1, 6.85])
        edge.lineCapStyle = .round
        if let ground {
            stroke(edge, ground, 5.5)
        } else {
            edge.lineWidth = 5.5
            edge.stroke(with: .destinationOut, alpha: 1)
        }
        context.restoreGState()
        stroke(UIBezierPath(rect: frame.insetBy(dx: 7, dy: 7)), color, 1.2)
        color.setFill()
        context.fill(CGRect(x: -44, y: -54, width: 88, height: 23))
        type(country?.id ?? String(format: "%02d", index + 1), 0, -43, 15, paper, width: 78, tracking: 3)
        for i in 0..<36 {
            let a = CGFloat(i) * .pi / 18
            rule(12 * cos(a), 4 + 12 * sin(a), 31 * cos(a), 4 + 31 * sin(a), color.withAlphaComponent(0.35))
        }
        if let country, let shape = Self.shapes[country.id] {
            color.setFill()
            shape.fill()
        } else {
            star(0, 4, 24, color)
        }
        let name = country?.name ?? "Passport"
        if wrapName, name.count > 15, let split = lineBreak(in: name) {
            type(String(name[..<split]), 0, 39, 10.5, color, width: 86)
            type(String(name[name.index(after: split)...]), 0, 50, 10.5, color, width: 86)
        } else {
            type(name, 0, 45, 14.5, color, width: 86)
        }
    }

    private static func lineBreak(in name: String) -> String.Index? {
        let center = name.index(name.startIndex, offsetBy: name.count / 2)
        return name.indices.filter { name[$0].isWhitespace }.min {
            abs(name.distance(from: $0, to: center)) < abs(name.distance(from: $1, to: center))
        }
    }

    // Wrap the antimeridian and retain nearby islands, without shrinking the stamp around distant territories.
    private static let shapes: [String: UIBezierPath] = {
        var result: [String: UIBezierPath] = [:]
        for (iso, regions) in Dictionary(grouping: GlobeAtlas.shared.regions, by: \.iso) {
            guard let country = CountryRepository.country(id: iso) else { continue }
            func point(_ p: CGPoint) -> CGPoint {
                var x = p.x - country.longitude
                if x > 180 { x -= 360 }
                if x < -180 { x += 360 }
                return CGPoint(x: x * cos(country.latitude * .pi / 180), y: p.y)
            }
            let paths = regions.flatMap(\.rings).compactMap { polygon -> UIBezierPath? in
                guard let ring = polygon.first, let first = ring.first else { return nil }
                let path = UIBezierPath()
                path.move(to: point(first))
                for p in ring.dropFirst() { path.addLine(to: point(p)) }
                path.close()
                return path
            }
            guard let principal = paths.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }) else { continue }
            let padding = max(principal.bounds.width, principal.bounds.height) * 1.2
            let nearby = principal.bounds.insetBy(dx: -padding, dy: -padding)
            let shape = UIBezierPath()
            for part in paths where nearby.intersects(part.bounds) { shape.append(part) }
            let bounds = shape.bounds
            guard bounds.width > 0 && bounds.height > 0 else { continue }
            let scale = min(66 / bounds.width, 57 / bounds.height)
            shape.apply(CGAffineTransform(translationX: 0, y: 4).scaledBy(x: scale, y: -scale)
                .translatedBy(x: -bounds.midX, y: -bounds.midY))
            result[iso] = shape
        }
        return result
    }()
}

@MainActor private func type(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: UIColor,
                             width: CGFloat = 398, tracking: CGFloat? = nil) {
    var font = tracking == nil ? UIFont(name: "Baskerville", size: size) ?? .systemFont(ofSize: size)
                              : UIFont.monospacedSystemFont(ofSize: size, weight: .semibold)
    var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: tracking ?? 0]
    let initial = text.size(withAttributes: attributes)
    if initial.width > width {
        let scale = width / initial.width
        font = font.withSize(size * scale)
        attributes[.font] = font
        attributes[.kern] = (tracking ?? 0) * scale
    }
    let bounds = text.size(withAttributes: attributes)
    text.draw(at: CGPoint(x: x - bounds.width / 2, y: y - bounds.height / 2), withAttributes: attributes)
}

@MainActor private func star(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: UIColor) {
    let path = UIBezierPath()
    for i in 0..<8 {
        let angle = CGFloat(i) * .pi / 4
        let r = i.isMultiple(of: 2) ? size : size * 0.26
        let point = CGPoint(x: x + cos(angle) * r, y: y + sin(angle) * r)
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    color.setFill()
    path.fill()
}

@MainActor private func rule(_ x: CGFloat, _ y: CGFloat, _ end: CGFloat, _ bottom: CGFloat, _ color: UIColor) {
    let path = UIBezierPath()
    path.move(to: CGPoint(x: x, y: y))
    path.addLine(to: CGPoint(x: end, y: bottom))
    stroke(path, color)
}

@MainActor private func stroke(_ path: UIBezierPath, _ color: UIColor, _ width: CGFloat = 0.8) {
    color.setStroke()
    path.lineWidth = width
    path.stroke()
}
