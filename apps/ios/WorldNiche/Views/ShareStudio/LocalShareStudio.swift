import SwiftUI

/// The renderer only takes what is visible on this card. It has no journal,
/// photo library, account, leaderboard or link-creation access.
enum LocalCard: Equatable {
    case postcard(Country, [UIImage], String?, String)
    case reading(Country, HistoricalFact?)
    case quiz(prompt: String, options: [String], streak: Int?)

    var title: String {
        switch self {
        case .postcard: "Make a postcard"
        case .reading: "Share a country"
        case .quiz: "Share a challenge"
        }
    }

    var identifier: String {
        switch self {
        case .postcard: "Postcard"
        case .reading: "Country"
        case .quiz: "Quiz"
        }
    }

    var label: String {
        switch self {
        case let .postcard(country, images, date, caption):
            let photos = images.count == 1 ? "1 photo" : "\(images.count) photos"
            return ["Postcard from \(country.name), \(photos).", date, caption].compactMap { $0 }.joined(separator: " ")
        case let .reading(country, fact):
            return [country.name, fact?.title, fact?.body, fact?.sourceName, fact?.sourceURL.absoluteString]
                .compactMap { $0 }.joined(separator: ". ")
        case let .quiz(prompt, options, streak):
            return ([prompt] + options + (streak.map { ["\($0)-day streak"] } ?? [])).joined(separator: ". ")
        }
    }

    var fitError: String {
        switch self {
        case .postcard: "Use a shorter message or fewer lines to fit the postcard."
        case .reading: "Try Story, hide the reading, or share the full story as text."
        case .quiz: "Try Story to fit the question and all four choices."
        }
    }
}

private struct PrintRequest: Equatable {
    let card: LocalCard
    let palette: StudioPalette
    let format: StudioFormat

    @MainActor func render() -> UIImage? {
        if case let .postcard(_, _, _, caption) = card,
           caption.count > 160 || caption.components(separatedBy: .newlines).count > 8 { return nil }
        if case let .quiz(prompt, options, _) = card,
           prompt.count > 300 || options.count != 4 { return nil }
        let size = CGSize(width: 432, height: 432 / format.ratio)
        // Expand rather than truncate. If no type size fits, disable export
        // and ask the owner to shorten the text or choose a taller format.
        for scale in [1, 0.85, 0.72] as [CGFloat] {
            var art = LocalCardArtwork(card: card, palette: palette, scale: scale, artHeight: 100 * scale)
            let measure = ImageRenderer(content: art.frame(width: size.width))
            measure.scale = 3
            var needed = CGFloat.infinity
            measure.render { natural, _ in needed = natural.height }
            guard needed <= size.height else { continue }
            art.artHeight += size.height - needed
            let page = art
                .frame(width: size.width, height: size.height)
                .background(palette.ground)
                .environment(\.colorScheme, .light)
                .environment(\.layoutDirection, .leftToRight)
            let renderer = ImageRenderer(content: page)
            renderer.proposedSize = ProposedViewSize(size)
            renderer.scale = 3
            renderer.isOpaque = true
            if let image = renderer.uiImage, image.size == size { return image }
        }
        return nil
    }
}

struct LocalShareStudio<Options: View>: View {
    let card: LocalCard
    @ViewBuilder let options: () -> Options
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("studio.palette") private var palette = StudioPalette.pine
    @AppStorage("studio.format") private var format = StudioFormat.portrait
    @State private var printed: PrintRequest?
    @State private var image: UIImage?

    private var request: PrintRequest { PrintRequest(card: card, palette: palette, format: format) }
    private var transition: Animation? { reduceMotion ? nil : .snappy(duration: 0.3) }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let wide = proxy.size.width >= 700 && !type.isAccessibilitySize
                if wide {
                    HStack(spacing: 0) {
                        preview(height: max(100, proxy.size.height - 38)).frame(maxWidth: .infinity)
                        ScrollView { controls }
                            .scrollBounceBehavior(.basedOnSize)
                            .safeAreaInset(edge: .bottom, spacing: 0) { actions }
                            .frame(width: min(proxy.size.width * 0.5, 440))
                    }.padding(.horizontal, 12)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            preview(height: max(268, min(580, proxy.size.height * (format == .story ? 0.64 : 0.54))))
                            controls
                            if type.isAccessibilitySize { actions }
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) { if !type.isAccessibilitySize { actions } }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background {
                RadialGradient(colors: [palette.muted.opacity(0.65), palette.ground.opacity(0.08), .clear],
                               center: UnitPoint(x: 0.45, y: 0.35), startRadius: 24, endRadius: 440)
                    .background(Palette.paper).ignoresSafeArea()
                    .animation(transition, value: palette)
            }
            .foregroundStyle(Palette.pine)
            .navigationTitle(card.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button.haptic("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("close\(card.identifier)")
                }
            }
            .task(id: request) {
                let next = request
                if case let .postcard(_, _, _, text) = next.card,
                   case let .postcard(_, _, _, previous) = printed?.card, previous != text {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                image = next.render()
                printed = next
            }
        }
    }

    private func preview(height: CGFloat) -> some View {
        ZStack {
            if let image, let printed {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                    .accessibilityLabel(printed.card.label)
                    .accessibilityIdentifier(card.identifier.lowercased() + "Preview")
                    .frame(maxWidth: 500, maxHeight: height)
            } else if printed == request {
                Label(card.fitError, systemImage: "text.badge.xmark").padding()
            } else {
                ProgressView().frame(height: height)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 15)
        .frame(maxWidth: .infinity)
        .animation(transition, value: format)
    }

    private var controls: some View {
        VStack(spacing: 14) {
            StudioStyleControls(palette: $palette, format: $format)
            VStack(alignment: .leading, spacing: 16) { options() }
                .padding(.horizontal, 22)
        }
        .padding(.vertical, 12).frame(maxWidth: 500).frame(maxWidth: .infinity)
    }

    private var actions: some View {
        ShareImageActions(title: card.title, image: printed == request ? image : nil,
                          identifier: "share\(card.identifier)Image")
            .frame(maxWidth: 500).frame(maxWidth: .infinity)
            .padding(.vertical, 6).background(Palette.paper)
    }
}

struct CountryShareStudio: View {
    let country: Country
    let fact: HistoricalFact?
    @State private var includeReading = true

    private var shareText: String {
        guard includeReading, let fact else { return "I’m exploring \(country.name) with WorldNiche." }
        return "\(country.name) · \(fact.title)\n\n\(fact.body)\n\n\(fact.sourceName): \(fact.sourceURL.absoluteString)"
    }

    var body: some View {
        LocalShareStudio(card: .reading(country, includeReading ? fact : nil)) {
            if fact != nil {
                Toggle("Include this reading", isOn: $includeReading).accessibilityIdentifier("includeReading")
            }
            ShareLink(item: shareText) {
                Label(includeReading && fact != nil ? "Share text with source link" : "Share as text",
                      systemImage: "text.alignleft")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered).accessibilityIdentifier("shareCountryText")
        }
    }
}

struct QuizShareStudio: View {
    let question: QuizQuestion
    let streak: Int
    @State private var includeStreak = false

    var body: some View {
        let choices = question.options.compactMap { CountryRepository.country(id: $0)?.name }
        LocalShareStudio(card: .quiz(prompt: question.prompt, options: choices, streak: includeStreak ? streak : nil)) {
            Toggle("Include my \(streak)-day streak", isOn: $includeStreak)
                .accessibilityIdentifier("includeStreak")
            Text("Your answer and friends’ scores stay private.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }
    }
}
