import SwiftUI

/// The first frame and session restore run concurrently. Keep the globe alive
/// through a slow restore, then let the destination show through the zoom.
struct WorldOpening: View {
    let ready: Bool
    let finished: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var rendered = false
    @State private var minimumMet = false
    @State private var zoom = false

    var body: some View {
        GeometryReader { proxy in
            let diameter = max(1, min(320, min(proxy.size.width, proxy.size.height) * 0.66))
            // The rendered sphere is smaller than its SceneKit viewport. Cover
            // the longest diagonal even on the unfolded display.
            let cover = hypot(proxy.size.width, proxy.size.height) * GlobeViewport.initialScale / diameter * 1.12
            VStack(spacing: 18) {
                WorldGlobeView(countries: CountryRepository.countries, selectedCountry: nil,
                               spinToken: 0, allowsCountrySelection: false, mode: .opening, firstFrame: { rendered = true }, onSelect: { _ in })
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(zoom ? cover : 1)
                    .offset(y: zoom ? 34 : 0)
                    .accessibilityHidden(true)
                Text("WorldNiche")
                    .font(.system(size: 40, weight: .medium, design: .serif))
                    .tracking(-1.2).foregroundStyle(Palette.pine)
                    .opacity(zoom ? 0 : 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.paper.ignoresSafeArea())
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: phase == .active ? rendered : nil) {
            // The scene can draw off screen before iOS removes its launch snapshot.
            guard phase == .active else { return }
            // Count the visible spin from the first SceneKit frame. If rendering
            // is unavailable, never hold a restored session behind the splash.
            if !reduceMotion {
                do { try await Task.sleep(for: .milliseconds(rendered ? 800 : 2400)) }
                catch { return }
            }
            minimumMet = true
        }
        .task(id: phase == .active && ready && minimumMet) {
            guard phase == .active && ready && minimumMet else { return }
            if !reduceMotion && rendered {
                withAnimation(.timingCurve(0.48, 0, 0.28, 1, duration: 0.84)) { zoom = true }
                // Let the corners fill before the destination fades through.
                do { try await Task.sleep(for: .milliseconds(910)) } catch { return }
            }
            finished()
        }
    }
}

/// These examples are local illustrations. No account content is loaded here.
struct WelcomeArtwork: View {
    let wide: Bool
    let compact: Bool
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let stories = [
        ("Where next?", "Spin the globe for a trip inspired by your favorite places."),
        ("Fill your Passport", "Turn trips from your photos into stamps. See where friends have been."),
        ("Rank your travels", "Keep a journal of your trips and put the countries you love on top.")
    ]

    var body: some View {
        VStack(spacing: compact ? 10 : 18) {
            Text("WorldNiche")
                .scaledFont(size: 40, weight: .medium, design: .serif)
                .tracking(-1.2).lineLimit(1).minimumScaleFactor(0.55)
                .accessibilityAddTraits(.isHeader)
            TabView(selection: $page) {
                WorldGlobeView(countries: CountryRepository.countries, selectedCountry: nil,
                               spinToken: 0, allowsCountrySelection: false, mode: .opening, onSelect: { _ in })
                    .allowsHitTesting(false).padding(5).tag(0)
                samplePassport.tag(1)
                sampleList.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: compact ? 166 : wide ? 222 : 246)
            .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(stories[page].0).font(.title2.bold()).accessibilityIdentifier("welcomeTitle")
                Text(stories[page].1).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 316)
            }
            .frame(minHeight: 88, alignment: .top)
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { page = (page + 1) % stories.count }
            } label: {
                HStack(spacing: 7) {
                    ForEach(stories.indices, id: \.self) { index in
                        Capsule().fill(page == index ? Palette.pine : Palette.pine.opacity(0.22))
                            .frame(width: page == index ? 24 : 7, height: 7)
                    }
                }.frame(width: 120, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Next preview")
            .accessibilityValue("\(page + 1) of \(stories.count)")
            .accessibilityIdentifier("welcomeNext")
            .padding(.vertical, -10)
        }
    }

    private var samplePassport: some View {
        VStack(spacing: 10) {
            HStack {
                Image("AppLogo").renderingMode(.template).resizable().scaledToFit().frame(width: 24)
                Text("PASSPORT").font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(3)
                Spacer()
                Image(systemName: "airplane")
            }
            PassportMap(countries: ["MA", "BR", "JP", "GR", "CA"].compactMap { CountryRepository.country(id: $0) })
        }
        .foregroundStyle(PassportMap.gold).padding(16).frame(maxWidth: compact ? 240 : 300)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 20))
        .rotationEffect(.degrees(-5))
    }

    private var sampleList: some View {
        VStack(spacing: 6) {
            ForEach(Array(["🇯🇵   Japan", "🇲🇦   Morocco", "🇮🇹   Italy"].enumerated()), id: \.offset) { index, name in
                HStack(spacing: 18) {
                    Text("\(index + 1)").foregroundStyle(Palette.clay).monospacedDigit()
                    Text(name)
                    Spacer()
                    Image(systemName: "line.3.horizontal").foregroundStyle(Palette.muted)
                }
                .font(.system(size: 17, weight: .medium))
                .padding(.horizontal, 18).frame(height: compact ? 42 : 54)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
                .offset(x: CGFloat(index - 1) * 9)
            }
        }.frame(maxWidth: 254).shadow(color: .black.opacity(0.06), radius: 5, y: 3)
    }
}
