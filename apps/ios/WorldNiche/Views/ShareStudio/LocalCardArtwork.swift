import SwiftUI

/// Fixed print typography, independent of the reader’s Dynamic Type setting.
/// The studio supplies a full, spoken description alongside the raster image.
struct LocalCardArtwork: View {
    let card: LocalCard
    let palette: StudioPalette
    let scale: CGFloat
    var artHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 15 * scale) {
            masthead
            switch card {
            case let .postcard(country, photos, _, caption):
                picture(country, photos)
                destination(country)
                if !caption.isEmpty {
                    Text(verbatim: caption).font(.system(size: 23 * scale, design: .serif)).italic()
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                }
            case let .reading(country, fact):
                picture(country, [])
                if let fact { story(fact, country: country) }
                else { destination(country) }
            case let .quiz(prompt, options, streak):
                challenge(prompt: prompt, options: options, streak: streak)
            }
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 26).padding(.vertical, 29)
        .overlay(alignment: .top) { postalEdge }
        .overlay(alignment: .bottom) { postalEdge }
    }

    private var masthead: some View {
        HStack(spacing: 6) {
            Image("AppLogo").renderingMode(.template).resizable().scaledToFit().frame(width: 28, height: 28)
            Text("WorldNiche").font(.system(size: 20, weight: .medium, design: .serif))
            Spacer()
            Group {
                switch card {
                case let .postcard(_, _, date, _): Text(date?.uppercased() ?? "POSTCARD")
                case .reading: Text("FIELD NOTES")
                case .quiz: Text("DAILY QUIZ")
                }
            }.font(.system(size: 12, weight: .semibold, design: .monospaced))
                .tracking(1.8).lineLimit(1).minimumScaleFactor(0.65)
        }.foregroundStyle(palette.accent)
    }

    private var postalEdge: some View {
        Canvas { context, size in
            for i in 0..<20 {
                let x = CGFloat(i) * 23
                var path = Path()
                path.addLines([CGPoint(x: x, y: -1), CGPoint(x: x - 8, y: size.height + 1)])
                context.stroke(path, with: .color(i.isMultiple(of: 2) ? palette.muted : palette.accent), lineWidth: 11)
            }
        }.frame(height: 7).clipped()
    }

    private func picture(_ country: Country, _ photos: [UIImage]) -> some View {
        GeometryReader { geometry in
            let size = geometry.size
            if photos.isEmpty {
                PostcardChart(country: country, palette: palette)
            } else {
                let side = photos.count == 1 ? CGFloat(0) : size.width * 0.33
                HStack(spacing: 4) {
                    photo(photos[0], width: photos.count == 1 ? size.width : size.width - side - 4, height: size.height)
                    if photos.count > 1 {
                        VStack(spacing: 4) {
                            ForEach(1..<photos.count, id: \.self) { i in
                                photo(photos[i], width: side, height: photos.count == 2 ? size.height : (size.height - 4) / 2)
                            }
                        }
                    }
                }
            }
        }
        .frame(height: artHeight)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.ink.opacity(0.25), lineWidth: 1))
    }

    private func photo(_ image: UIImage, width: CGFloat, height: CGFloat) -> some View {
        Image(uiImage: image).resizable().scaledToFill().frame(width: width, height: height).clipped()
    }

    private func destination(_ country: Country) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("A LITTLE OF").font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .tracking(2.5).foregroundStyle(palette.accent)
                Text(country.name).font(.system(size: 47 * scale, weight: .medium, design: .serif)).tracking(-1.5)
                    .lineLimit(2).minimumScaleFactor(0.5)
            }
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                Text(country.flag).font(.system(size: 28))
                Text(country.id).font(.system(size: 12, design: .monospaced)).tracking(2)
            }
            .frame(width: 70, height: 70)
            .overlay(Circle().stroke(palette.accent, style: StrokeStyle(lineWidth: 2, dash: [2, 3])))
            .overlay(Circle().inset(by: 5).stroke(palette.accent, lineWidth: 1))
            .rotationEffect(.degrees(10))
        }
    }

    private func story(_ fact: HistoricalFact, country: Country) -> some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            Text(country.name.uppercased()).font(.system(size: 13, weight: .semibold, design: .monospaced))
                .tracking(2).foregroundStyle(palette.accent).lineLimit(1).minimumScaleFactor(0.65)
            Text(verbatim: fact.title).font(.system(size: 33 * scale, weight: .medium, design: .serif)).tracking(-0.8)
            Text(verbatim: fact.body).font(.system(size: 19 * scale, design: .serif)).lineSpacing(1.5)
            Rectangle().fill(palette.accent.opacity(0.55)).frame(height: 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: fact.sourceName).font(.system(size: 14 * scale, weight: .medium))
                Text(verbatim: fact.sourceURL.absoluteString).font(.system(size: 11 * scale, design: .monospaced))
            }.foregroundStyle(palette.accent)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func challenge(prompt: String, options: [String], streak: Int?) -> some View {
        VStack(spacing: 17 * scale) {
            ZStack {
                Canvas { context, size in
                    context.translateBy(x: size.width / 2, y: size.height / 2)
                    for i in 0..<36 {
                        let shape = Path(ellipseIn: CGRect(x: -size.width / 2, y: -size.height / 6,
                                                          width: size.width, height: size.height / 3))
                        context.stroke(shape, with: .color(palette.accent.opacity(0.45)), lineWidth: 0.7)
                        context.rotate(by: .degrees(5))
                        if i == 17 { context.scaleBy(x: 0.86, y: 0.86) }
                    }
                }.aspectRatio(1, contentMode: .fit)
                GeometryReader { proxy in
                    let diameter = min(proxy.size.width, proxy.size.height) * 0.5
                    Image(systemName: "globe").resizable().scaledToFit().padding(6)
                        .foregroundStyle(palette.accent).background(palette.ground, in: Circle())
                        .frame(width: diameter, height: diameter)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .frame(height: artHeight)
            Text(verbatim: prompt).font(.system(size: 36 * scale, weight: .medium, design: .serif))
                .tracking(-0.8).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<2, id: \.self) { column in
                            let i = row * 2 + column
                            HStack(spacing: 9) {
                                Text(["A", "B", "C", "D"][i])
                                    .font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(palette.accent)
                                Text(verbatim: options[i]).font(.system(size: 18, weight: .medium))
                                    .lineLimit(3).minimumScaleFactor(0.68)
                            }
                            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                            .padding(.horizontal, 12)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.muted))
                        }
                    }
                }
            }
            Text(streak.map { "MY \($0)-DAY STREAK" } ?? "ONE GUESS  •  FOUR COUNTRIES")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .tracking(1.7).foregroundStyle(palette.accent)
        }
    }
}

/// A detail from the bundled Natural Earth atlas, centered on the catalog
/// coordinates. No trace of a trip, city or device location enters the map.
private struct PostcardChart: View {
    let country: Country
    let palette: StudioPalette
    private static let land: [(String, Path, CGRect)] = GlobeAtlas.shared.regions.map { region in
        var path = Path()
        for polygon in region.rings {
            for ring in polygon {
                path.addLines(ring)
                path.closeSubpath()
            }
        }
        return (region.iso, path, region.bounds)
    }

    var body: some View {
        let land = Self.land
        Canvas { context, size in
            let unit = max(size.width / 90, size.height / 155)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: unit, y: -unit)
            for offset in [-360, 0, 360] {
                var tile = context
                tile.translateBy(x: CGFloat(offset) - country.longitude, y: -country.latitude)
                for (code, path, bounds) in land {
                    guard abs(CGFloat(offset) + bounds.midX - country.longitude) <= bounds.width / 2 + size.width / (2 * unit),
                          abs(bounds.midY - country.latitude) <= bounds.height / 2 + size.height / (2 * unit) else { continue }
                    tile.fill(path, with: .color(code == country.id ? palette.accent : palette.muted), style: FillStyle(eoFill: true))
                    tile.stroke(path, with: .color(palette.ground), lineWidth: 0.24)
                }
            }
            var grid = Path()
            for n in stride(from: -80, through: 80, by: 10) {
                let p = CGFloat(n)
                grid.addLines([CGPoint(x: p, y: -80), CGPoint(x: p, y: 80)])
                grid.addLines([CGPoint(x: -80, y: p), CGPoint(x: 80, y: p)])
            }
            context.stroke(grid, with: .color(palette.ink.opacity(0.22)), lineWidth: 0.13)
            for radius: CGFloat in [2, 3.5, 6] {
                let disc = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
                if radius == 2 { context.fill(disc, with: .color(palette.accent)) }
                context.stroke(disc, with: .color(radius == 2 ? palette.ground : palette.ink), lineWidth: radius == 2 ? 0.7 : 0.23)
            }
        }
        .background(palette.ink.opacity(0.05))
    }
}
