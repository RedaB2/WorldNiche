import SwiftUI

/// "On the line". One string for each star level, with every country hanging
/// from the level it earned. Hold a stamp and carry it to change your mind.
struct TravelJournalView: View {
    @Environment(SocialStore.self) private var social
    @Environment(OpenCountryPage.self) private var openPage
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @Environment(\.layoutDirection) private var direction
    let openPassport: () -> Void
    @State private var line = JournalLine()
    @State private var selected: String?
    /// Whether the person opened this page. Beside the strings one always shows.
    @State private var opened = false
    @State private var showsSheet = false
    @State private var paneWork = CountryPage.Work()
    @State private var sheetWork = CountryPage.Work()
    @State private var page: PresentationDetent = .fraction(0.65)
    @State private var notice: Notice?
    /// The order on screen. A drop that no longer matches it goes back.
    @State private var seen: TravelStore.StarsSnapshot?
    @ScaledMetric(relativeTo: .caption) private var caption: CGFloat = 11.5

    private struct Notice: Equatable { let id = UUID(), text: String }
    private var travel: TravelStore { social.travel }
    /// Where an editor or album is open. The page stays there until it closes.
    private var busy: Host? { paneWork.isOpen ? .pane : sheetWork.isOpen ? .sheet : nil }
    private enum Host { case pane, sheet }

    var body: some View {
        NavigationStack {
            GeometryReader { bounds in
                let space = JournalSpace(bounds, caption: caption, simple: type.isAccessibilitySize)
                let beside = space.page > 0
                let showsPage = opened && (beside ? busy == .sheet : busy != .pane)
                HStack(spacing: 0) {
                    if beside || busy == .pane, !travel.countries.isEmpty {
                        pane
                            .frame(width: beside ? space.page + bounds.safeAreaInsets.leading : 0)
                            .padding(.leading, beside ? -bounds.safeAreaInsets.leading : 0)
                            .padding(.trailing, space.fold)
                            .opacity(beside ? 1 : 0).accessibilityHidden(!beside)
                    }
                    strings(space, showsPage: showsPage)
                }
                // Opening or closing the phone moves the page between the two. Only the person closes it.
                .sheet(isPresented: $showsSheet) { sheet(space) }
                .onChange(of: showsPage, initial: true) { showsSheet = showsPage }
                // Unfolding also takes the sheet down, but by then the page belongs beside the strings.
                .onChange(of: showsSheet) {
                    guard !showsSheet, showsPage else { return }
                    if busy == nil { opened = false } else { showsSheet = true }
                }
                .onChange(of: beside) { pin(beside) }
                .onChange(of: space.detent) { if page != .large { page = space.detent } }
                .onChange(of: showsPage ? space.sheet - bounds.safeAreaInsets.bottom : 0, initial: true) { _, covered in
                    line.cancel()
                    openPage.close = covered > 0 ? { opened = false } : nil
                    line.covered = covered
                }
            }
            .background(Palette.paper).foregroundStyle(Palette.pine)
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .bottom) { toast }
        }
        .task { await social.refreshCountryRatings() }
        .onChange(of: phase) { if phase != .active { line.cancel() } }
        .onDisappear {
            line.rest()
            openPage.close = nil
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: line.lifts)
        .sensoryFeedback(.selection, trigger: line.crossings)
        .sensoryFeedback(.impact(weight: .light), trigger: line.landings)
    }

    // MARK: Strings

    private func strings(_ space: JournalSpace, showsPage: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Journal").scaledFont(size: 36, design: .serif).tracking(-1)
                        .accessibilityAddTraits(.isHeader)
                    TravelSyncNotice(isQuiet: true)
                }
                .padding(.horizontal, 20).padding(.top, space.page > 0 ? 6 : 12).padding(.bottom, 4)
                if travel.countries.isEmpty {
                    EmptyJournal(space: space, action: openPassport)
                        .frame(maxWidth: .infinity, alignment: space.fold > 0 ? .leading : .center)
                } else if type.isAccessibilitySize {
                    JournalList(selected: space.page > 0 ? selected : nil, open: { open($0, space) }, move: move)
                } else {
                    JournalBoard(line: line, space: space, selected: space.page > 0 ? shown : showsPage ? selected : nil,
                                 open: { open($0, space) }, move: move)
                }
            }
            .padding(.bottom, showsPage ? space.sheet : 40)
        }
        .scrollClipDisabled()
        .refreshable {
            await social.syncTravel()
            await social.refreshCountryRatings()
        }
        .onScrollGeometryChange(for: Int.self) { Int($0.visibleRect.minY / 70) } action: { _, _ in line.showVisible() }
        .accessibilityIdentifier("journalStrings")
        .onAppear { connect(space) }
        .onChange(of: travel.countries) { connect(space) }
        .onChange(of: space) { connect(space) }
        .onChange(of: reduceMotion) { line.reduceMotion = reduceMotion }
    }

    private func connect(_ space: JournalSpace) {
        line.reduceMotion = reduceMotion
        line.drop = { id, place in
            let result = move(id, place, seen)
            seen = travel.starsSnapshot
            line.accept(levels: levels)
            return result
        }
        if line.isDragging, travel.starsSnapshot != seen { say("Your Journal just changed. Try again.") }
        seen = travel.starsSnapshot
        var string = space.string
        string.mirrored = direction == .rightToLeft
        line.update(levels: levels, space: string)
        line.appear()
        pin(space.page > 0)
    }

    /// Beside the strings, the page starts with the favorite and then stays with
    /// that country, wherever its new stars take it.
    private func pin(_ beside: Bool) {
        if let selected, !travel.countries.contains(where: { $0.id == selected }) {
            self.selected = nil
            opened = false
            paneWork.clear()
            sheetWork.clear()
        }
        if beside, selected == nil { selected = travel.countries.first?.id }
    }

    /// Loose countries first, then one star to five.
    private var levels: [[String]] {
        var result = Array(repeating: [String](), count: 6)
        for country in travel.countries { result[country.stars ?? 0].append(country.id) }
        return result
    }

    @discardableResult
    private func move(_ id: String, _ place: JournalStrings.Place, _ snapshot: TravelStore.StarsSnapshot? = nil) -> Bool {
        let isFirst = social.sharesStars && !travel.hasSharedStars
        switch travel.rate(id, stars: place.level == 0 ? nil : place.level, at: place.index, replacing: snapshot) {
        case .saved:
            // Someone who starts by dragging has not seen the note on the country page.
            if isFirst, travel.hasSharedStars { say(CountryStars.note) }
            return true
        case .unchanged: return false
        case .blocked(let reason):
            say(reason)
            return false
        }
    }

    private func say(_ text: String) {
        notice = Notice(text: text)
        AccessibilityNotification.Announcement(text).post()
    }

    @ViewBuilder private var toast: some View {
        ZStack {
            if let notice {
                Text(notice.text).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 24).padding(.bottom, 16)
                    .transition(.opacity)
                    .accessibilityIdentifier("journalNotice")
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(3.5))
                        if !Task.isCancelled { self.notice = nil }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: notice)
        .allowsHitTesting(false)
    }

    // MARK: Country page

    /// Beside the strings something is always open.
    private var shown: String? { selected ?? travel.countries.first?.id }

    private func open(_ id: String, _ space: JournalSpace) {
        guard line.acceptsTap else { return }
        selected = id
        opened = true
        guard space.page == 0 else { return }
        sheetWork.clear()
        page = space.detent
        if !type.isAccessibilitySize {
            Task {
                // Give the page its extra length before scrolling into it.
                try? await Task.sleep(for: .milliseconds(30))
                line.reveal(id, below: 8)
            }
        }
    }

    private func rated(_ id: String) {
        guard !type.isAccessibilitySize else { return }
        // Another finger may still be holding a stamp in its old place.
        line.cancel()
        seen = travel.starsSnapshot
        line.accept(levels: levels)
        line.celebrate(id)
        if line.covered > 0, page != .large { line.reveal(id, below: 8) }
    }

    @ViewBuilder private var pane: some View {
        if let country = shown.flatMap(CountryRepository.country) {
            CountryPage(country: country, isPane: true, rated: rated, work: paneWork) { pin(true) }
                .id(country.id)
                .transition(.opacity)
        }
    }

    @ViewBuilder private func sheet(_ space: JournalSpace) -> some View {
        if let country = selected.flatMap(CountryRepository.country) {
            CountryPage(country: country, rated: rated, work: sheetWork) { opened = false }
                .id(country.id)
                .presentationDetents([space.detent, .large], selection: $page)
                .presentationBackgroundInteraction(.enabled(upThrough: space.detent))
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
                .presentationBackground(Palette.paper)
        }
    }
}

// MARK: - Layout

/// How the page divides on this display.
struct JournalSpace: Equatable {
    /// Width of the country page beside the strings, or zero when it opens as a sheet.
    let page: CGFloat
    /// Nothing is drawn across the fold itself.
    let fold: CGFloat
    let sheet: CGFloat
    let detent: PresentationDetent
    let string: JournalStrings.Space

    init(_ bounds: GeometryProxy, caption: CGFloat, simple: Bool) {
        self.init(size: bounds.size, insets: bounds.safeAreaInsets, hinge: ScreenHinge(bounds), caption: caption, simple: simple)
    }

    init(size: CGSize, insets: EdgeInsets, hinge: ScreenHinge, caption: CGFloat, simple: Bool) {
        let tall = size.height + insets.top + insets.bottom
        let upright = hinge.fold.flatMap { $0.height > $0.width ? $0 : nil }
        let across = hinge.fold.flatMap { $0.width > $0.height && hinge.isBent ? $0 : nil }
        if let upright {
            page = upright.minX
            fold = upright.width
        } else if size.width >= 700 {
            page = (size.width * (size.width >= 1000 ? 0.42 : 0.46)).rounded()
            fold = 0
        } else {
            page = 0
            fold = 0
        }
        // Half open, the page takes the lower half and the strings stay above the hinge.
        if let across {
            sheet = tall - across.maxY - insets.top
            detent = .height(max(260, size.height - across.maxY))
        } else {
            sheet = tall * 0.65
            detent = .fraction(0.65)
        }
        let usable = size.width - page - fold
        let narrow = usable < 390
        string = .init(width: usable + insets.trailing, usable: usable,
                       stamp: page > 0 && usable < 500 ? 80 : narrow ? 82 : 88,
                       hung: (page > 0 && usable < 500 ? 156 : 170) + max(0, caption - 11.5) * 1.4)
    }
}

// MARK: - Board

private struct JournalBoard: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.layoutDirection) private var direction
    let line: JournalLine
    let space: JournalSpace
    let selected: String?
    let open: (String) -> Void
    let move: (String, JournalStrings.Place, TravelStore.StarsSnapshot?) -> Bool

    var body: some View {
        let countries = Dictionary(uniqueKeysWithValues: social.travel.countries.map { ($0.id, $0) })
        let levels = Dictionary(grouping: social.travel.countries) { $0.stars ?? 0 }
        let positions = Dictionary(uniqueKeysWithValues: levels.values.flatMap { $0.enumerated().map { ($1.id, $0) } })
        let codes = countries.keys.sorted()
        let index = Dictionary(uniqueKeysWithValues: codes.enumerated().map { ($1, $0) })
        ZStack(alignment: .topLeading) {
            JournalHold(line: line)
            ForEach(line.rows) { row in
                StringView(row: row, line: line, width: space.string.width, mirrored: direction == .rightToLeft,
                           usable: space.string.usable, fold: space.fold)
                    .accessibilitySortPriority(Double(row.level * 10_000 + 9_999))
            }
            ForEach(line.hangers) { hanger in
                if let country = countries[hanger.id], let place = CountryRepository.country(id: hanger.id) {
                    let position = positions[country.id] ?? 0
                    HangingStamp(hanger: hanger, line: line, country: place, index: index[hanger.id] ?? 0, entry: country,
                                 position: position, count: levels[country.stars ?? 0]?.count ?? 0, isSelected: selected == hanger.id, open: open, move: move)
                        .accessibilitySortPriority(Double((country.stars ?? 0) * 10_000 + 9_998 - position))
                        .zIndex(hanger.isLifted ? 3 : hanger.isRaised ? 2 : 1)
                }
            }
        }
        // Every position is already worked out for the reading direction.
        .environment(\.layoutDirection, .leftToRight)
        .frame(width: space.string.width, height: line.height, alignment: .topLeading)
        .padding(.trailing, space.string.usable - space.string.width)
        .accessibilityElement(children: .contain)
        .tourTarget(.journal)
    }
}

private struct StringView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let row: JournalRow
    let line: JournalLine
    let width: CGFloat
    let mirrored: Bool
    let usable: CGFloat
    /// The twine runs on over the fold to the country page. Nothing else does.
    let fold: CGFloat

    var body: some View {
        // Each string already starts a little outside its own page.
        let reach = max(0, fold - 8)
        ZStack(alignment: .topLeading) {
            if row.level > 0 {
                StringPath(points: row.points, before: mirrored ? 0 : reach, after: mirrored ? reach : 0).stroke(Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.16), lineWidth: 2)
                    .offset(y: 2.5)
                StringPath(points: row.points, before: mirrored ? 0 : reach, after: mirrored ? reach : 0)
                    .stroke(row.isTarget ? Palette.clay : contrast == .increased ? Twine.trail : Twine.onPaper,
                            style: StrokeStyle(lineWidth: row.isTarget ? 3 : 2, lineCap: .round))
            }
            // Halfway down a long level, the string under a carried stamp says which one it is.
            if row.line == 0 || (row.isTarget && line.isDragging) {
                Group {
                    if row.level > 0 { StarLevel(stars: row.level) }
                    else { Text("Not rated yet").scaledFont(size: 13).foregroundStyle(row.isTarget ? Palette.clay : Palette.muted) }
                }
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("level_\(row.level)")
                .scaleEffect(line.targetLevel == row.level ? 1.35 : 1, anchor: mirrored ? .trailing : .leading)
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: line.targetLevel == row.level)
                .frame(width: usable - 40, alignment: mirrored ? .trailing : .leading)
                .offset(x: 20, y: -3)
            }
        }
        .frame(width: width, height: 60, alignment: .topLeading)
        .offset(y: row.y)
        .allowsHitTesting(false)
    }
}

struct StringPath: Shape {
    let points: [CGPoint]
    var before: CGFloat = 0
    var after: CGFloat = 0

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        guard var last = points.first else { return path }
        path.move(to: CGPoint(x: last.x - before, y: last.y - before * 0.12))
        if before > 0 { path.addLine(to: last) }
        for point in points.dropFirst() {
            path.addQuadCurve(to: point, control: CGPoint(x: (last.x + point.x) / 2, y: (last.y + point.y) / 2 + 4))
            last = point
        }
        if after > 0 { path.addLine(to: CGPoint(x: last.x + after, y: last.y - after * 0.12)) }
        return path
    }
}

private struct HangingStamp: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let hanger: JournalHanger
    let line: JournalLine
    let country: Country
    let index: Int
    let entry: JournalCountry
    let position: Int
    let count: Int
    let isSelected: Bool
    let open: (String) -> Void
    let move: (String, JournalStrings.Place, TravelStore.StarsSnapshot?) -> Bool

    var body: some View {
        let pose = hanger.pose, width = line.stamp, height = width * 128 / 108 + 24
        Button { open(country.id) } label: {
            StampFace(country: country, index: index, width: width, date: entry.visits.first?.monthLabel ?? "",
                      isSelected: isSelected, isLoose: hanger.isLoose)
        }
        .buttonStyle(SteadyStampStyle())
        .frame(width: width)
        .scaleEffect(hanger.isLifted ? 1.14 : 1, anchor: .top)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: hanger.isLifted)
        .rotationEffect(.degrees(pose.angle), anchor: UnitPoint(x: 0.5, y: -5 / height))
        .offset(x: pose.x - width / 2, y: pose.y + 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(country.name)
        .accessibilityValue(entry.spoken)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { open(country.id) }
        .modifier(StarActions(entry: entry, position: position, count: count) { _ = move(country.id, $0, nil) })
        .accessibilityIdentifier("hang_\(country.id)")
    }
}

/// Never redrawn while the stamp swings.
struct StampFace: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme
    let country: Country
    let index: Int
    let width: CGFloat
    let date: String
    let isSelected: Bool
    let isLoose: Bool

    var body: some View {
        let unit = width * 129 / 108, height = width * 128 / 108
        VStack(spacing: 5) {
            Image(uiImage: StampPictures.picture(country, index: index, width: width, scale: scale, dark: scheme == .dark))
                .frame(width: width, height: height)
                .frame(width: unit, height: height)
                .padding(.horizontal, (width - unit) / 2)
            Text(date).scaledFont(size: 11.5, weight: isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected ? Palette.clay : Palette.muted)
                .lineLimit(1).fixedSize()
                .frame(width: width)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .top) {
            StringPeg(isMarked: isSelected).offset(y: -15).opacity(isLoose ? 0 : 1).animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isLoose)
        }
        .contentShape(.rect)
    }
}

private struct SteadyStampStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// The same moves as a drag, for anyone who doesn't drag.
private struct StarActions: ViewModifier {
    let entry: JournalCountry
    let position: Int
    let count: Int
    let move: (JournalStrings.Place) -> Void

    @ViewBuilder var reorder: some View {
        if let stars = entry.stars {
            if position > 0 {
                Button("Move earlier", systemImage: "arrow.up") { move(.init(level: stars, index: position - 1)) }
            }
            if position < count - 1 {
                Button("Move later", systemImage: "arrow.down") { move(.init(level: stars, index: position + 1)) }
            }
        }
    }

    func body(content: Content) -> some View {
        content.accessibilityActions {
            reorder
            ForEach([5, 4, 3, 2, 1], id: \.self) { value in
                if value != entry.stars { Button("Give \(CountryStars.spoken(value))") { move(.init(level: value, index: 0)) } }
            }
            if entry.stars != nil { Button("Clear stars") { move(.init(level: 0, index: 0)) } }
        }
    }
}

extension JournalCountry {
    /// Stars, rank and date. The name comes first as the label.
    var spoken: String {
        [stars.map { CountryStars.spoken($0) } ?? "Not rated yet", rank.map { "Your number \($0)" }, visits.first?.travelDate]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

extension TravelVisit {
    /// Enough to recognize the trip under a stamp.
    var monthLabel: String {
        guard let year else { return "" }
        return month.map { "\(Self.tripCalendar.shortMonthSymbols[$0 - 1]) \(String(year))" } ?? String(year)
    }
}

// MARK: - Largest text sizes

/// The same order as plain rows, with room for large text.
private struct JournalList: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme
    let selected: String?
    let open: (String) -> Void
    let move: (String, JournalStrings.Place, TravelStore.StarsSnapshot?) -> Bool

    var body: some View {
        let countries = social.travel.countries
        let codes = countries.map(\.id).sorted()
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach([5, 4, 3, 2, 1, 0], id: \.self) { stars in
                let level = countries.filter { ($0.stars ?? 0) == stars }
                if !level.isEmpty {
                    Group {
                        if stars > 0 { StarLevel(stars: stars, size: 15) } else { Text("Not rated yet").font(.headline) }
                    }
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("level_\(stars)")
                    .padding(.top, 22).padding(.bottom, 4)
                    ForEach(Array(level.enumerated()), id: \.element.id) { position, entry in
                        if let country = CountryRepository.country(id: entry.id) {
                            let actions = StarActions(entry: entry, position: position, count: level.count) {
                                _ = move(entry.id, $0, nil)
                            }
                            Button { open(entry.id) } label: {
                                HStack(alignment: .top, spacing: 16) {
                                    Image(uiImage: StampPictures.picture(country, index: codes.firstIndex(of: entry.id) ?? 0,
                                                                         width: 58, scale: scale, dark: scheme == .dark))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(country.name).font(.headline)
                                        Group {
                                            if let rank = entry.rank { Text("Your no. \(rank)") }
                                            if let date = entry.visits.first?.monthLabel, !date.isEmpty { Text(date) }
                                        }
                                        .font(.subheadline).foregroundStyle(Palette.muted)
                                    }
                                    .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 10)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(country.name)
                            .accessibilityValue(entry.spoken)
                            .accessibilityAddTraits(selected == entry.id ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { open(entry.id) }
                            .modifier(actions)
                            .accessibilityIdentifier("hang_\(entry.id)")
                            if stars > 0 && level.count > 1 {
                                Menu {
                                    actions.reorder
                                } label: {
                                    Label("Reorder", systemImage: "arrow.up.arrow.down")
                                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                                }
                                .accessibilityLabel("Reorder \(country.name)")
                                .accessibilityIdentifier("reorder_\(entry.id)")
                                .padding(.bottom, 10)
                            }
                            Divider().overlay(Palette.line)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .tourTarget(.journal)
    }
}

// MARK: - Empty

private struct EmptyJournal: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let space: JournalSpace
    let action: () -> Void
    @State private var sway = false

    var body: some View {
        // One string over the whole page. The words keep to one side of a fold.
        let split = space.page > 0
        let usable = split && space.fold == 0 ? space.page + space.string.usable : split ? space.page : space.string.usable
        let width = space.page + space.fold + space.string.width
        VStack(spacing: 26) {
            ZStack(alignment: .topLeading) {
                let path = StringPath(points: [CGPoint(x: -8, y: 26), CGPoint(x: usable / 2, y: 46), CGPoint(x: width + 8, y: 14)])
                path.stroke(Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.16), lineWidth: 2).offset(y: 2.5)
                path.stroke(Twine.onPaper, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                ZStack(alignment: .top) {
                    FirstStopTag(unit: 1.15).padding(.top, 9)
                    StringPeg()
                }
                .rotationEffect(.degrees(sway ? 2.5 : -2.5), anchor: UnitPoint(x: 0.5, y: 0.12))
                .position(x: usable / 2, y: 67)
            }
            .frame(width: width, height: 120)
            .padding(.trailing, usable - width)
            .accessibilityHidden(true)
            VStack(spacing: 16) {
                Text("Log a place you’ve been and it hangs here.")
                    .scaledFont(size: 21, design: .serif).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button.haptic(action: action) {
                    Text("Log your first visit").font(.headline).padding(.horizontal, 10).frame(minHeight: 34)
                }
                .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
                .controlSize(.large).buttonBorderShape(.capsule)
                .accessibilityIdentifier("journalFirstVisit")
            }
            .padding(.horizontal, 28)
            .tourTarget(.journal)
        }
        .frame(width: usable)
        .padding(.top, 26)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("emptyTravelJournal")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.9).repeatForever(autoreverses: true)) { sway = true }
        }
    }
}
