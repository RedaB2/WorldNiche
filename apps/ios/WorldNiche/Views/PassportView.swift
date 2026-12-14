import SwiftUI

struct PassportView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var year: Int?
    @State private var selected: Country?
    @State private var log = false
    @State private var findingVisits = false
    @State private var preview = false
    @State private var map = false
    @State private var manageLinks = false
    @State private var removal: TravelStore.Removal?
    @State private var ranking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let summary = PassportSummary(social.travel.visits, year: year)
        NavigationStack {
            GeometryReader { bounds in
                let wide = bounds.size.width >= 750 && !typeSize.isAccessibilitySize
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 26))
                                  : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        heading(summary)
                        TravelSyncNotice()
                        layout {
                            VStack(spacing: 16) {
                                booklet(summary).tourTarget(.passport)
                                if !summary.stamps.isEmpty {
                                    visitActions
                                    PostVisitOffer()
                                }
                            }
                            stamps(summary)
                        }
                        Button("Manage Passport links", systemImage: "link") { manageLinks = true }
                            .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                            .accessibilityIdentifier("passportLinks")
                    }.padding(20).frame(maxWidth: 1024).frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("passportScroll")
                .refreshable { await social.syncTravel() }
            }
            .foregroundStyle(Palette.pine).background(Palette.paper)
            .toolbar(.hidden, for: .navigationBar)
            .confirmVisitRemoval($removal)
            .sheet(isPresented: $ranking) {
                NavigationStack {
                    VStack(spacing: 0) {
                        TravelSyncNotice()
                        CountryRankingView()
                    }
                    .frame(maxWidth: .infinity)
                    .background(Palette.paper)
                    .navigationTitle("Rank countries").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { ranking = false } }
                }
            }
            .sheet(isPresented: $log) { VisitEditor() }
            .fullScreenCover(isPresented: $findingVisits) {
                PhotoCountryReview { year = nil; findingVisits = false }
            }
            .sheet(item: $selected) { country in
                PassportCountryView(country: country, year: summary.year)
            }
            .fullScreenCover(isPresented: $preview) {
                PassportStudio(summary: summary)
            }
            .sheet(isPresented: $manageLinks) { PassportLinkManager() }
            .sheet(isPresented: $map) {
                PassportMapDetail(year: summary.year)
            }
            .onChange(of: summary.years) { _, years in
                if let year, !years.contains(year) { self.year = nil }
            }
        }
    }

    private func heading(_ summary: PassportSummary) -> some View {
        HStack {
            Text("Passport").scaledFont(size: 36, design: .serif).tracking(-1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if !summary.years.isEmpty {
                Menu {
                    Picker("Period", selection: $year) {
                        Text("Lifetime").tag(Int?.none)
                        ForEach(summary.years, id: \.self) { item in Text(String(item)).tag(Int?.some(item)) }
                    }
                } label: {
                    HStack { Text(summary.period); Image(systemName: "chevron.down").font(.caption2) }
                        .font(.subheadline.weight(.medium))
                }.buttonStyle(.glass).accessibilityIdentifier("passportPeriod")
            }
            if !summary.visits.isEmpty {
                Button("Share Passport", systemImage: "square.and.arrow.up") { preview = true }
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                    .accessibilityIdentifier("sharePassport")
            }
        }
    }

    private func booklet(_ summary: PassportSummary) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image("AppLogo").renderingMode(.template).resizable().scaledToFit().frame(width: 39, height: 39)
                Text("WorldNiche").scaledFont(size: 21, weight: .medium, design: .serif)
                Spacer()
                Text(summary.period.uppercased()).scaledFont(size: 11, weight: .medium, design: .monospaced)
                    .tracking(1.5)
            }.foregroundStyle(PassportMap.gold).padding(.horizontal, 18).padding(.top, 14)
            Button {
                map = true
            } label: {
                PassportMap(countries: summary.stamps.map(\.country))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption).foregroundStyle(.white).padding(14)
                    }
            }.buttonStyle(.plain).accessibilityLabel("View visited countries on map")
                .accessibilityIdentifier("passportMap")
            HStack {
                Text(social.needsProfileSetup ? "World traveler" : social.profile?.ownerDisplayName ?? "World traveler")
                    .scaledFont(size: 24, design: .serif).foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                Spacer()
            }.padding(.horizontal, 22).padding(.bottom, 18)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                statistic(summary.stamps.count == 1 ? "Country" : "Countries", summary.stamps.count, "passportCountries")
                statistic(summary.visits.count == 1 ? "Visit" : "Visits", summary.visits.count, "passportVisits")
                statistic(summary.regions.count == 1 ? "Region" : "Regions", summary.regions.count, "passportRegions")
            }
            .padding(.vertical, 16).padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .background(Palette.card)
        }
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.19, blue: 0.18),
                                                Color(red: 0.15, green: 0.32, blue: 0.25)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Palette.line))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 5)
    }

    private func statistic(_ name: String, _ count: Int, _ id: String) -> some View {
        VStack(spacing: 3) {
            Text(String(count)).scaledFont(size: 34, weight: .medium, design: .serif)
                .monospacedDigit().contentTransition(.numericText())
                .accessibilityIdentifier(id)
            Text(name).font(.footnote).foregroundStyle(Palette.muted)
        }.frame(maxWidth: .infinity)
    }

    private var visitActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { visitButtons }.fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 10) { visitButtons }
        }
        .font(.subheadline.weight(.semibold))
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var visitButtons: some View {
        Button.haptic { log = true } label: {
            Label("Log visit", systemImage: "plus").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
        .accessibilityIdentifier("passportLogVisit")
        Button.haptic { findingVisits = true } label: {
            Label("Find visits in Photos", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).tint(Palette.pine)
        .accessibilityIdentifier("passportFindVisits")
    }

    @ViewBuilder private var stampHeading: some View {
        Text("Country stamps").scaledFont(size: 26, design: .serif)
        Button("Rank countries", systemImage: "list.number") { ranking = true }
            .font(.subheadline.weight(.medium)).buttonStyle(.bordered)
            .accessibilityIdentifier("passportRanking")
    }

    private func stamps(_ summary: PassportSummary) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if summary.stamps.isEmpty {
                VStack(spacing: 14) {
                    Text("Log a visit for your first stamp.")
                        .scaledFont(size: 23, design: .serif)
                        .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    visitActions
                    PostVisitOffer()
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { stampHeading }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) { stampHeading }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14)], spacing: 16) {
                    ForEach(summary.stamps) { stamp in
                        Button { selected = stamp.country } label: {
                            CountryStamp(stamp: stamp)
                                .id(stamp.visits.map(\.id))
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.75).combined(with: .opacity))
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("stamp_\(stamp.id)")
                        .contextMenu {
                            Button("View visits", systemImage: "book") { selected = stamp.country }
                            Button(role: .destructive) {
                                removal = social.travel.removal(ofCountry: stamp.id, year: summary.year)
                            } label: {
                                Label(summary.year.map { "Delete \(String($0)) stamp" } ?? "Delete stamp", systemImage: "trash")
                            }
                            .accessibilityIdentifier("deleteStamp_\(stamp.id)")
                        }
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.65).combined(with: .opacity))
                    }
                }
                .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
                .animation(reduceMotion ? nil : .snappy(duration: 0.38), value: summary.stamps.map(\.id))
                if summary.timedVisits > 0 {
                    let count = summary.timedVisits == 1 ? "1 visit" : "\(summary.timedVisits) visits"
                    let days = summary.days == 1 ? "1 day" : "\(summary.days) days"
                    Label("\(days) logged across \(count)", systemImage: "calendar")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        }.frame(maxWidth: .infinity)
    }
}

private struct CountryStamp: View {
    let stamp: PassportSummary.Stamp
    @Environment(\.colorScheme) private var scheme

    private func stampInk(_ seed: Int) -> Color {
        let jade = Color(red: 0.06, green: 0.39, blue: 0.39)
        let rust = Color(red: 0.61, green: 0.28, blue: 0.18)
        let inks: [Color] = scheme == .dark
            ? [Palette.pine, .orange, .mint, .cyan] : [Palette.pine, rust, jade, .indigo]
        return inks[seed % inks.count]
    }

    var body: some View {
        let seed = stamp.id.utf8.reduce(0) { $0 + Int($1) }
        let ink = stampInk(seed)
        VStack(spacing: 4) {
            HStack {
                Text(stamp.id)
                Spacer()
                Text(stamp.visits.count == 1 ? "1 VISIT" : "\(stamp.visits.count) VISITS")
            }.scaledFont(size: 11, weight: .semibold, design: .monospaced).tracking(1)
            Text(stamp.country.flag).font(.title).accessibilityHidden(true)
            Text(stamp.country.name).scaledFont(size: 19, weight: .medium, design: .serif)
                .multilineTextAlignment(.center).foregroundStyle(Palette.pine)
            Text(stamp.visits.first?.travelDate.uppercased() ?? "")
                .scaledFont(size: 11, design: .monospaced)
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 128)
        .background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(ink.opacity(0.8), lineWidth: 1.6))
        .overlay(RoundedRectangle(cornerRadius: 14).inset(by: 5).stroke(ink.opacity(0.6), style: StrokeStyle(lineWidth: 0.7, dash: [2, 2])))
        .foregroundStyle(ink)
        .rotationEffect(.degrees(Double(seed % 5) - 2))
    }
}

/// Project bundled Natural Earth boundaries once. No network tiles or location access.
struct PassportMap: View {
    let countries: [Country]
    static let gold = Color(red: 0.98, green: 0.81, blue: 0.5)
    private static let borders: [(String, Path)] = GlobeAtlas.shared.regions.map { region in
        var path = Path()
        for polygon in region.rings {
            for ring in polygon {
                path.addLines(ring.map { CGPoint(x: $0.x + 180, y: 86 - $0.y) })
                path.closeSubpath()
            }
        }
        return (region.iso, path)
    }

    var body: some View {
        let paths = Self.borders
        let ids = Set(countries.map(\.id))
        Canvas { context, size in
            context.scaleBy(x: size.width / 360, y: size.height / 152)
            var grid = Path()
            for x in stride(from: 0, through: 360, by: 30) {
                grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: 152))
            }
            for y in stride(from: 26, through: 146, by: 30) {
                grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: 360, y: y))
            }
            context.stroke(grid, with: .color(.white.opacity(0.12)), lineWidth: 0.4)
            for (code, path) in paths {
                context.fill(path, with: .color(ids.contains(code) ? Self.gold : Color(red: 0.41, green: 0.58, blue: 0.5)),
                             style: FillStyle(eoFill: true))
                context.stroke(path, with: .color(Palette.forest.opacity(0.6)), lineWidth: 0.35)
            }
            for country in countries {
                let center = CGPoint(x: country.longitude + 180, y: 86 - country.latitude)
                let dot = Path(ellipseIn: CGRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5))
                context.fill(dot, with: .color(.white))
                context.stroke(dot, with: .color(Palette.clay), lineWidth: 1.6)
            }
        }
        .aspectRatio(360.0 / 152, contentMode: .fit).clipped()
        .accessibilityElement().accessibilityLabel(countries.map(\.name).joined(separator: ", "))
    }
}

private struct PassportMapDetail: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SocialStore.self) private var social
    @State var year: Int?
    @State private var focus: Country?
    var body: some View {
        let visits = social.travel.visits.filter { year == nil || $0.year == year }
        let summary = PassportSummary(visits, year: year)
        NavigationStack {
            ScrollView {
                ScrollView([.vertical, .horizontal]) {
                    PassportMap(countries: summary.stamps.map(\.country)).frame(width: 800)
                }.frame(height: 320).defaultScrollAnchor(.center).background(Palette.forest)
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(summary.regions, id: \.self) { region in
                        Eyebrow(text: region)
                        ForEach(summary.stamps.filter { $0.country.travelRegion == region }) { stamp in
                            Button { focus = stamp.country } label: {
                                HStack {
                                    Text(stamp.country.flag)
                                    Text(stamp.country.name)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }.frame(minHeight: 44)
                            }
                        }
                    }
                }.padding(20)
            }.background(Palette.paper).navigationTitle(summary.period).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
                .sheet(item: $focus) { PassportCountryView(country: $0, year: year) }
                .onChange(of: visits.isEmpty) { if visits.isEmpty { dismiss() } }
        }
    }
}

private struct PassportCountryView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let country: Country
    // Keep the opened period fixed if deleting its last visit resets Passport to Lifetime.
    @State var year: Int?
    @State private var logging = false
    @State private var removal: TravelStore.Removal?
    var body: some View {
        let visits = social.travel.visits.filter { $0.countryId == country.id && (year == nil || $0.year == year) }
        NavigationStack {
            List {
                ForEach(visits) { visit in
                    SwipeableVisit(visit: visit, group: visits, year: year, removal: $removal)
                }
                Button("Log another visit", systemImage: "plus") { logging = true }
                    .buttonStyle(.bordered).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .listStyle(.insetGrouped).scrollContentBackground(.hidden)
            .refreshable { await social.syncTravel() }
            .confirmVisitRemoval($removal)
            .onChange(of: visits.isEmpty) { if visits.isEmpty { dismiss() } }
            .background(Palette.paper).navigationTitle(country.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
                .sheet(isPresented: $logging) { VisitEditor(country: country) }
        }
    }
}
