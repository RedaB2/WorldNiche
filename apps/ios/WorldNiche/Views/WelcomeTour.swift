import SwiftUI

enum RootTab: Hashable { case discover, journal, passport, profile }

enum TourStop: Int, CaseIterable {
    case search, spin, passport, journal, profile

    var tab: RootTab {
        switch self {
        case .search, .spin: .discover
        case .passport: .passport
        case .journal: .journal
        case .profile: .profile
        }
    }

    var title: String {
        switch self {
        case .search: "Start anywhere"
        case .spin: "Let the globe choose"
        case .passport: "Collect your stamps"
        case .journal: "Rank your trips"
        case .profile: "Find your people"
        }
    }

    var detail: String {
        switch self {
        case .search: "Look up a country or capital to hear local music and explore its history."
        case .spin: "Tap Where next? for a destination. Your travel style and rankings can shape future picks."
        case .passport: "Log a visit or look for trips in Photos. Each country gets a stamp on your map."
        case .journal: "Open Rank countries to put your favorites first. Swipe left on a visit to remove it."
        case .profile: "Add a friend to compare Passports. You can replay this tour in Settings."
        }
    }
}

@MainActor @Observable
final class WelcomeTour {
    var stop: TourStop?
    var frames: [TourStop: CGRect] = [:]

    func start() { frames.removeAll(); stop = .search }
    func advance() {
        if let stop { self.stop = TourStop(rawValue: stop.rawValue + 1) }
    }
}

private struct TourTarget: ViewModifier {
    let stop: TourStop
    @Environment(WelcomeTour.self) private var tour: WelcomeTour?

    func body(content: Content) -> some View {
        content.background {
            if tour?.stop == stop {
                Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    tour?.frames[stop] = $0
                }
            }
        }
    }
}

extension View {
    func tourTarget(_ stop: TourStop) -> some View { modifier(TourTarget(stop: stop)) }
}

struct TourOverlay: View {
    let stop: TourStop
    @Environment(WelcomeTour.self) private var tour
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.frame(in: .global)
            let usable = bounds.insetBy(dx: 14, dy: 8)
            let target = (tour.frames[stop] ?? .zero).insetBy(dx: -7, dy: -6).intersection(usable)
            let visible = !target.isNull && target.height > 18
            let above = visible && target.midY > bounds.midY
            let room = above ? target.minY - bounds.minY : bounds.maxY - target.maxY
            let anchored = visible && room > 238 && !type.isAccessibilitySize
            ZStack(alignment: .top) {
                Color.black.opacity(0.65).ignoresSafeArea()
                    .overlay {
                        if visible {
                            RoundedRectangle(cornerRadius: 18)
                                .frame(width: target.width, height: target.height)
                                .position(x: target.midX - bounds.minX, y: target.midY - bounds.minY)
                                .blendMode(.destinationOut)
                        }
                    }
                    .compositingGroup()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                if visible {
                    RoundedRectangle(cornerRadius: 18).stroke(PassportMap.gold, lineWidth: 2)
                        .frame(width: target.width, height: target.height)
                        .position(x: target.midX - bounds.minX, y: target.midY - bounds.minY)
                        .allowsHitTesting(false)
                }
                VStack(spacing: 0) {
                    if above { Spacer(minLength: 0) }
                    card.frame(maxWidth: 410)
                    if !above { Spacer(minLength: 0) }
                }
                .padding(.horizontal, 18)
                .padding(.top, anchored && !above ? target.maxY - bounds.minY + 16 : 18)
                .padding(.bottom, anchored && above ? bounds.maxY - target.minY + 16 : 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(stop)
                .transition(.opacity)
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: stop)
        }
        .accessibilityAction(.escape) { tour.stop = nil }
        .task(id: stop) { focused = true }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .vertical) {
                copy.fixedSize(horizontal: false, vertical: true)
                ScrollView { copy }
            }
            HStack {
                Button("Skip") { tour.stop = nil }
                    .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("tourSkip")
                Spacer()
                Button { tour.advance() } label: {
                    Text(stop == .profile ? "Done" : "Next")
                        .font(.headline).foregroundStyle(Palette.forest)
                        .padding(.horizontal, 22).frame(minHeight: 46)
                        .background(PassportMap.gold, in: Capsule())
                }
                .accessibilityIdentifier("tourNext")
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .foregroundStyle(.white)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(.white.opacity(0.2)))
        .shadow(color: .black.opacity(0.16), radius: 15, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(stop.rawValue + 1) of \(TourStop.allCases.count)")
                .font(.subheadline.monospacedDigit()).foregroundStyle(PassportMap.gold)
            Text(stop.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tourTitle").accessibilityFocused($focused)
            Text(stop.detail).font(.body).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
