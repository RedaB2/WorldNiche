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
        case .journal: "Hang your favorites"
        case .profile: "Find your people"
        }
    }

    var upgradeDetail: String {
        switch self {
        case .search: "Discover and Atlas now live in Explore. Tap the bookmark for your saved countries, private notes and reading history."
        case .spin: "Try Where next? for a trip idea. In Travel style, choose Personalize to use your visits and stars."
        case .passport: "Log a country you’ve visited or find trips in Photos. Reading about a country doesn’t give it a stamp."
        case .journal: "Your countries now hang by their stars. Tap a stamp to rate it, or hold it and move it to another string."
        case .profile: "Compare Passports with friends. Open Settings to change reminders or replay the tour."
        }
    }

    var detail: String {
        switch self {
        case .search: "Look up a country or capital to hear local music and explore its history."
        case .spin: "Tap Where next? for a destination. Your travel style and stars can shape future picks."
        case .passport: "Log a visit or look for trips in Photos. Each country gets a stamp on your map."
        case .journal: "Tap a stamp to give it stars and add photos. Hold it to move it to another string."
        case .profile: "Add a friend to compare Passports. You can replay this tour in Settings."
        }
    }
}

@MainActor @Observable
final class WelcomeTour {
    var stop: TourStop?
    var frames: [TourStop: CGRect] = [:]

    private(set) var isUpgrade = false
    private(set) var destination = RootTab.discover

    func start(upgrade: Bool = false) {
        frames.removeAll()
        isUpgrade = upgrade
        destination = upgrade ? .passport : .discover
        stop = .search
    }

    func skip() {
        destination = .discover
        stop = nil
    }

    func interrupt(destination: RootTab = .discover) {
        isUpgrade = false
        self.destination = destination
        stop = nil
    }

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
        .accessibilityAction(.escape) { tour.skip() }
        .task(id: stop) { focused = true }
    }

    private var nextLabel: String {
        if stop != .profile { return "Next" }
        return tour.isUpgrade ? "Open Passport" : "Done"
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .vertical) {
                copy.fixedSize(horizontal: false, vertical: true)
                ScrollView { copy }
            }
            HStack {
                Button("Skip") { tour.skip() }
                    .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("tourSkip")
                Spacer()
                Button { tour.advance() } label: {
                    Text(nextLabel)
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
            let detail = type.isAccessibilitySize && stop == .journal
                ? "Tap a country to give it stars or add photos. Use Reorder to move countries with the same stars."
                : tour.isUpgrade ? stop.upgradeDetail : stop.detail
            Text(detail).font(.body).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
