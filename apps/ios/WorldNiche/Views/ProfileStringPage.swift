import SwiftUI

/// Pull Profile down and the portrait fills the top of the page. The dashed trail
/// tightens into a string and the two chosen stamps hang from it.
struct ProfileStringPage<Portrait: View, Sections: View>: View {
    let name: String
    let countries: [Country]
    let stamps: [Country]
    let visits: Int
    let disabled: Bool
    let onSelect: (ProfileStampSide) -> Void
    let onEdit: () -> Void
    let onLogVisit: () -> Void
    let refresh: () async -> Void
    @ViewBuilder let portrait: Portrait
    @ViewBuilder let sections: Sections

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var progress: CGFloat = 0
    @State private var pull: CGFloat = 0
    @State private var isOpen = false
    @State private var held = false
    @State private var scrolling = false
    @State private var returning = false
    @State private var dimmed = false
    @State private var commits = 0
    /// Header content that does not fit on screen while open, usually from larger text.
    @State private var overflow: CGFloat = 0
    @State private var swing = StringSwing()
    @State private var position = ScrollPosition()
    @State private var settling: Task<Void, Never>?


    var body: some View {
        GeometryReader { bounds in
            let space = ProfileStringSpace(bounds, stamps: stamps.count, largeText: dynamicTypeSize.isAccessibilitySize)
            ScrollView {
                ProfileStringLayout(progress: progress, pull: pull, space: space, isOpen: isOpen, swing: swing,
                                    name: name, countries: countries, stamps: stamps, visits: visits,
                                    disabled: disabled, settling: returning, overflow: overflow,
                                    onSelect: onSelect, onEdit: onEdit, onLogVisit: onLogVisit,
                                    setOpen: setOpen, flick: flick, measured: { overflow = $0 }, portrait: portrait, sections: sections)
                    .opacity(dimmed ? 0 : 1)
            }
            .scrollPosition($position)
            .scrollDisabled(returning)
            .scrollClipDisabled()
            .scrollEdgeEffectHidden(isOpen || returning, for: .top)
            .scrollIndicators(isOpen || returning ? .hidden : .automatic)
            .onScrollPhaseChange { _, phase in
                held = phase == .interacting
                scrolling = phase != .idle
                if phase == .idle, !isOpen, !returning {
                    pull = 0
                    progress = 0
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                scrolled(to: y, threshold: space.threshold)
            }
        }
        .background(Palette.paper)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Profile").font(.headline).foregroundStyle(Palette.pine)
                    .opacity(isOpen ? 0 : 1)
                    .animation(.easeOut(duration: 0.2).delay(isOpen ? 0 : 0.35), value: isOpen)
                    .accessibilityHidden(isOpen)
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: commits)
        .onDisappear {
            settling?.cancel()
            returning = false
            swing = StringSwing()
        }
    }

    private func scrolled(to y: CGFloat, threshold: CGFloat) {
        // The first layout moves the offset too. Only a real scroll can start the morph.
        guard scrolling else { return }
        let distance = max(0, -y)
        if pull != distance { pull = distance }
        if isOpen {
            if held, y > 36 + overflow { setOpen(false) }
            return
        }
        guard !returning, !disabled else { return }
        if !reduceMotion {
            let preview = min(1, distance / threshold) * ProfileStringLayout<Portrait, Sections>.preview
            if progress != preview { progress = preview }
        }
        if held, distance >= threshold { setOpen(true) }
    }

    private func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        commits += 1
        settling?.cancel()
        // Pulling used to refresh the page. It still does, once the photo has landed.
        if open {
            Task {
                try? await Task.sleep(for: .seconds(1))
                await refresh()
            }
        }
        returning = !open
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.12)) { dimmed = true } completion: {
                progress = isOpen ? ProfileStringLayout<Portrait, Sections>.open : 0
                if !isOpen { position.scrollTo(edge: .top) }
                withAnimation(.easeIn(duration: 0.18)) { dimmed = false }
            }
            isOpen = open
            settling = Task {
                do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
                returning = false
            }
            return
        }
        let duration = open ? 0.75 : 0.55
        withAnimation(open ? .linear(duration: duration) : .timingCurve(0.3, 0.45, 0.35, 1, duration: duration)) {
            isOpen = open
            progress = open ? ProfileStringLayout<Portrait, Sections>.open : 0
            if !open { position.scrollTo(edge: .top) }
        }
        if open {
            // The weight drops onto the string as the photo reaches its full size.
            let landing = Date.now.addingTimeInterval(duration * 0.6)
            swing = StringSwing(landing: landing)
        }
        settling = Task {
            do { try await Task.sleep(for: .seconds(open ? 7 : duration)) } catch { return }
            returning = false
            swing = StringSwing()
        }
    }

    private func flick(_ distance: CGFloat) {
        guard isOpen, !reduceMotion else { return }
        swing.flick(distance, at: .now)
        settling?.cancel()
        settling = Task {
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            swing = StringSwing()
        }
    }
}

// MARK: - Motion

/// A damped spring solved for any moment, so a dropped frame never changes the motion.
struct DampedSpring: Equatable {
    var stiffness: Double
    var damping: Double
    var value = 0.0
    var velocity = 0.0
    var start = Date.distantPast

    func state(at date: Date) -> (value: Double, velocity: Double) {
        let t = date.timeIntervalSince(start)
        guard t > 0 else { return (value, 0) }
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

struct StringSwing: Equatable {
    private(set) var moving = false
    /// Vertical give of the string in points, then the angle of each stamp in degrees.
    private(set) var give = [DampedSpring(stiffness: 150, damping: 6.5), DampedSpring(stiffness: 150, damping: 6.5)]
    private(set) var tilt = [DampedSpring(stiffness: 52, damping: 1.9), DampedSpring(stiffness: 61, damping: 1.9)]

    init() {}

    init(landing: Date) {
        moving = true
        for i in 0..<2 {
            give[i].velocity = 330 - Double(i) * 60
            give[i].start = landing
            tilt[i].velocity = i == 0 ? 250 : -250
            tilt[i].start = landing
        }
    }

    mutating func flick(_ distance: CGFloat, at date: Date) {
        moving = true
        for i in 0..<2 { tilt[i].push(-Double(distance) * (i == 0 ? 7 : 5.5), limit: 300, at: date) }
    }
}

// MARK: - Geometry

/// Where the open header goes on this display. Everything is measured from the
/// top of the page's safe area, below the navigation bar.
struct ProfileStringSpace: Equatable {
    let size: CGSize
    let insets: EdgeInsets
    let photo: CGRect
    let corner: CGFloat
    /// Leading edge of the page content while open. Zero when it sits below the photo.
    let column: CGFloat
    /// Height reserved above the name while open.
    let header: CGFloat
    let unit: CGFloat
    /// Horizontal run of the string, and its height before it sags.
    let string: ClosedRange<CGFloat>
    let line: CGFloat

    init(_ bounds: GeometryProxy, stamps: Int, largeText: Bool) {
        var fold: CGRect?
        var bent = false
        if #available(iOS 27.1, *) {
            let region = bounds.reservedRegions(kind: .division, options: .includeInactive).first
            fold = region?.frame
            bent = region?.isActive == true
        }
        self.init(size: bounds.size, insets: bounds.safeAreaInsets, fold: fold, bent: bent,
                  stamps: stamps, largeText: largeText)
    }

    init(size: CGSize, insets: EdgeInsets, fold: CGRect?, bent: Bool, stamps: Int, largeText: Bool) {
        self.size = size
        self.insets = insets
        let full = size.width + insets.leading + insets.trailing
        let tall = size.height + insets.top + insets.bottom
        // How far the stamps reach below the string, in units.
        let reach: CGFloat = stamps == 0 ? 72 : stamps == 1 ? 142 : 136
        if full > tall {
            // Wide displays put the photo beside the page. An unfolded Duo splits at its hinge.
            let hinge = fold.flatMap { $0.height > $0.width ? $0 : nil }
            let edge = hinge?.minX ?? size.width / 2
            photo = CGRect(x: -insets.leading, y: -insets.top, width: edge + insets.leading, height: tall)
            corner = 0
            column = hinge?.maxX ?? edge
            header = 12
            unit = min(1.5, max(0.8, min(edge / 320, size.height / 420)))
            string = -insets.leading...edge
            line = size.height - (reach + 14) * unit
        } else {
            // Large tablets keep a framed photo. Phones and the Duo go edge to edge.
            let framed = full > 720
            let width = framed ? 620 : full
            corner = framed ? 36 : 0
            let top = framed ? 8 : -insets.top
            // Half open, everything on the string stays above the hinge and the name starts under it.
            let hinge = bent ? fold.flatMap { $0.width > $0.height && $0.minY > 180 ? $0 : nil } : nil
            // Larger text needs more of the screen for the name and buttons.
            let tallest = min(width * 1.245, tall * (largeText ? 0.42 : 0.57), hinge.map { $0.minY - top } ?? .infinity)
            // A half-open photo is short, so smaller stamps keep the string below the face.
            unit = min(hinge == nil ? 1.5 : 1, max(0.9, min(full / 320, tallest / 330)))
            let overhang = stamps == 0 ? 0 : 38 * unit
            let bottom = min(top + tallest, hinge.map { $0.minY - overhang } ?? .infinity)
            let below = hinge.map { $0.maxY + 12 } ?? bottom + (stamps == 0 ? 14 : overhang + (stamps == 1 ? 12 : 8))
            photo = CGRect(x: (size.width + insets.trailing - insets.leading - width) / 2, y: top,
                           width: width, height: bottom - top)
            column = 0
            header = below
            string = -insets.leading...(size.width + insets.trailing)
            line = bottom + overhang - reach * unit
        }
    }

    /// Overscroll that opens the photo. A short screen gives less for the same drag.
    var threshold: CGFloat { min(84, (size.height + insets.top + insets.bottom) * 0.13) }

    /// The existing shelf: portrait in the middle, one stamp on each side.
    var shelf: CGFloat { min(size.width, 458) / 402 }
    var shelfHeight: CGFloat { 170 * shelf }
    var face: CGPoint { CGPoint(x: size.width / 2, y: 85 * shelf) }
    func rest(_ side: ProfileStampSide) -> CGPoint {
        CGPoint(x: size.width / 2 + (side == .left ? -130 : 130) * shelf, y: (side == .left ? 75 : 82) * shelf)
    }
}

private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
private func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: mix(a.x, b.x, t), y: mix(a.y, b.y, t)) }

private func ramp(_ value: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
    let t = min(1, max(0, (value - from) / (to - from)))
    return t * t * (3 - 2 * t)
}

/// Lets a line grow into the page instead of popping in.
private struct Reveal: Layout {
    let amount: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(proposal) else { return .zero }
        return CGSize(width: size.width, height: size.height * amount)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

// MARK: - Page

/// Animatable, so the photo, the string and the page below share one set of values on every frame.
private struct ProfileStringLayout<Portrait: View, Sections: View>: View, Animatable {
    /// How far the morph follows the finger before it commits.
    static var preview: CGFloat { 0.13 }
    /// Fully open. Every ramp below ends by here, so closing moves on its first frame.
    static var open: CGFloat { 0.5 }

    var progress: CGFloat
    let pull: CGFloat
    let space: ProfileStringSpace
    let isOpen: Bool
    let swing: StringSwing
    let name: String
    let countries: [Country]
    let stamps: [Country]
    let visits: Int
    let disabled: Bool
    let settling: Bool
    let overflow: CGFloat
    let onSelect: (ProfileStampSide) -> Void
    let onEdit: () -> Void
    let onLogVisit: () -> Void
    let setOpen: (Bool) -> Void
    let flick: (CGFloat) -> Void
    let measured: (CGFloat) -> Void
    let portrait: Portrait
    let sections: Sections

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private var summary: String {
        guard !countries.isEmpty else { return "No visits yet" }
        return "\(countries.count == 1 ? "1 country" : "\(countries.count) countries") · \(visits == 1 ? "1 visit" : "\(visits) visits")"
    }

    var body: some View {
        let grow = ramp(progress, Self.preview, 0.42)
        let detail = ramp(progress, 0.36, Self.open)
        let landed = isOpen && progress >= 0.42
        // Beside the photo, the page steps out of the way instead of sliding across it.
        let aside = space.column > 0 ? ramp(progress, Self.preview, 0.19) * (1 - ramp(progress, 0.38, Self.open)) : 0
        VStack(spacing: 24) {
            VStack(spacing: 0) {
                Color.clear.frame(height: mix(space.shelfHeight, space.header, grow) + 14 * ramp(progress, 0, Self.preview) * (1 - grow))
                Text(name)
                    .scaledFont(size: 38, weight: .semibold, design: .serif)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .accessibilityIdentifier("profileName")
                Reveal(amount: grow) {
                    Text(summary).font(.subheadline).foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.top, 2)
                        .accessibilityIdentifier("profileSummary")
                }
                .opacity(detail)
                .accessibilityHidden(!isOpen)
                if countries.isEmpty {
                    Reveal(amount: grow) {
                        Button.haptic("Log your first visit", systemImage: "plus", action: onLogVisit)
                            .font(.callout.weight(.semibold)).foregroundStyle(.white)
                            .buttonStyle(.glassProminent).tint(Palette.forest)
                            .padding(.top, 12).padding(.horizontal, 16)
                            .accessibilityIdentifier("logFirstVisit")
                    }
                    .opacity(detail)
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)
                }
                Button.haptic(action: onEdit) {
                    Label("Customize profile", image: "ProfileCustomize")
                        .font(.callout.weight(.semibold))
                        .frame(minHeight: 28)
                }
                .buttonStyle(.glass)
                .padding(.top, 12)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("editProfile")
            }
            .foregroundStyle(Palette.pine)
            .disabled(disabled)
            .onGeometryChange(for: CGFloat.self) { proxy in
                landed ? max(0, (proxy.size.height + 12 - space.size.height).rounded()) : 0
            } action: { measured($0) }
            sections
        }
        .opacity(1 - aside)
        // A second tap on the closing photo must not land on whatever slides under the finger.
        .allowsHitTesting(!settling)
        .padding(.bottom, 24)
        .frame(maxWidth: 650)
        .frame(maxWidth: .infinity)
        .padding(.leading, space.column * grow)
        .background(alignment: .topLeading) {
            ProfileStringStage(progress: progress, pull: pull, space: space, isOpen: isOpen, settling: settling, swing: swing,
                               countries: countries, stamps: stamps, onSelect: onSelect, onEdit: onEdit,
                               setOpen: setOpen, flick: flick, portrait: portrait)
                .disabled(disabled)
        }
        // A short page can still scroll far enough to close the photo.
        .frame(minHeight: isOpen ? space.size.height + 60 + overflow : nil, alignment: .top)
    }
}

// MARK: - Portrait, string and stamps

private struct ProfileStringStage<Portrait: View>: View {
    let progress: CGFloat
    let pull: CGFloat
    let space: ProfileStringSpace
    let isOpen: Bool
    let settling: Bool
    let swing: StringSwing
    let countries: [Country]
    let stamps: [Country]
    let onSelect: (ProfileStampSide) -> Void
    let onEdit: () -> Void
    let setOpen: (Bool) -> Void
    let flick: (CGFloat) -> Void
    let portrait: Portrait
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var dragged: CGFloat?
    @State private var flickEnded = Date.distantPast
    @State private var lastTap = Date.distantPast
    @GestureState private var dragging = false

    private static var twine: Color { Color(red: 0.95, green: 0.87, blue: 0.72) }
    private static var trail: Color { Color(red: 0.73, green: 0.47, blue: 0.33) }

    private var swell: CGFloat { ramp(progress, 0, 0.13) }
    private var grow: CGFloat { ramp(progress, 0.13, 0.42) }
    private var isShelf: Bool { progress == 0 }
    /// Lifting a finger after a flick is not a tap, and neither is the rest of a double or triple tap.
    private func acceptsTap() -> Bool {
        let now = Date.now
        let repeated = now.timeIntervalSince(lastTap) < 0.6
        lastTap = now
        return !repeated && !settling && dragged == nil && now.timeIntervalSince(flickEnded) > 0.25
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image("ProfileTrail").resizable()
                .frame(width: 402 * space.shelf, height: 180 * space.shelf)
                .position(x: space.size.width / 2, y: 90 * space.shelf)
                .opacity(1 - ramp(progress, 0.04, 0.2))
                .accessibilityHidden(true)
            face
            TimelineView(.animation(paused: !swing.moving)) { time in
                let pegs = pegs(at: time.date)
                ZStack(alignment: .topLeading) {
                    if progress > 0 { line(through: pegs.map(\.point)) }
                    ForEach(ProfileStampSide.allCases) { side in stamp(side, pegs: pegs) }
                    if progress > 0 { clips(pegs) }
                }
            }
        }
        .frame(width: space.size.width, alignment: .topLeading)
        .simultaneousGesture(DragGesture(minimumDistance: 8).updating($dragging) { _, state, _ in state = true }.onChanged { value in
            // Up and down belong to the page. Sideways swings the stamps.
            guard dragged != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
            if let dragged { flick(value.translation.width - dragged) }
            dragged = value.translation.width
        }, isEnabled: isOpen)
        .onChange(of: dragging) { _, active in
            // Also runs when the system cancels the drag.
            guard !active, dragged != nil else { return }
            dragged = nil
            flickEnded = .now
        }
        .onAppear { appeared = true }
    }

    // MARK: Portrait

    private var face: some View {
        let circle = 125 * space.shelf * (1 + 0.28 * swell)
        let photo = space.photo
        let width = mix(circle, photo.width, grow)
        // Rubber banding stretches the photo upward so no gap opens above it.
        let stretch = pull * grow
        let height = mix(circle, photo.height, grow) + stretch
        let corner = mix(circle * mix(0.5, 0.27, swell), space.corner, grow)
        let center = mix(CGPoint(x: space.face.x, y: space.face.y + 12 * swell), CGPoint(x: photo.midX, y: photo.midY), grow)
        let shape = RoundedRectangle(cornerRadius: corner, style: corner * 2 >= min(width, height) - 1 ? .circular : .continuous)
        let frame = 1 - grow
        return Button.haptic {
            guard acceptsTap() else { return }
            if isOpen { setOpen(false) } else { onEdit() }
        } label: {
            portrait
                .frame(width: width, height: height)
                .background(Palette.card)
                .clipShape(shape)
                .overlay(alignment: .top) {
                    // Keeps the clock and battery readable over any photo.
                    LinearGradient(colors: [Palette.paper.opacity(0.6), Palette.paper.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: max(0, space.insets.top) + stretch)
                        .opacity(space.corner == 0 ? grow : 0)
                }
                .padding(4 * frame)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: corner + 4 * frame, style: .circular))
                .overlay(RoundedRectangle(cornerRadius: corner + 4 * frame, style: .circular)
                    .stroke(Color(red: 0.72, green: 0.59, blue: 0.31), lineWidth: 1.5).opacity(frame))
                .shadow(color: Color.brown.opacity(0.18 * frame), radius: 9, y: 6)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "pencil")
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Palette.forest, in: Circle())
                        .overlay(Circle().stroke(Palette.paper, lineWidth: 2))
                        .padding(4)
                        .opacity(1 - ramp(progress, 0.02, 0.13))
                }
                .contentShape(.rect)
        }
        .buttonStyle(SteadyButtonStyle())
        .accessibilityLabel(isOpen ? "Close portrait" : "Edit portrait")
        .accessibilityIdentifier("editProfilePortrait")
        .accessibilityAction(named: isOpen ? "Close portrait" : "Show large portrait") { setOpen(!isOpen) }
        .scaleEffect(appeared || reduceMotion ? 1 : 0.84)
        .animation(reduceMotion ? nil : .snappy(duration: 0.4), value: appeared)
        .position(x: center.x, y: center.y - stretch / 2)
    }

    // MARK: String

    private struct Peg {
        var point: CGPoint
        var angle: Double
    }

    private func pegs(at date: Date) -> [Peg] {
        let unit = space.unit
        // Center the pair in the usable width. A folded Duo keeps its tab bar and clock on one side.
        let run = space.column > 0 ? space.string.upperBound : space.size.width
        let places: [CGFloat] = stamps.count == 1 ? [0.5] : stamps.isEmpty ? [0.22, 0.78] : [0.27, 0.73]
        // Wide pages keep the pair close enough to read as one thing.
        let limit = stamps.isEmpty ? 190 * unit : 170 * unit
        let sag: CGFloat = stamps.count == 1 ? 22 : stamps.isEmpty ? 12 : 24
        return places.enumerated().map { i, place in
            let offset = min(limit, max(-limit, (place - 0.5) * run))
            let x = run / 2 + offset
            let give = CGFloat(swing.give[i].state(at: date).value)
            let y = space.line + (sag + give * 0.8) * unit
            return Peg(point: CGPoint(x: x, y: mix(space.face.y + 30, y, grow)),
                       angle: swing.tilt[i].state(at: date).value * Double(grow))
        }
    }

    private func line(through points: [CGPoint]) -> some View {
        let start = CGPoint(x: space.string.lowerBound - 8, y: mix(space.face.y, space.line, grow))
        let right = mix(space.size.width + space.insets.trailing, space.string.upperBound, grow)
        let end = CGPoint(x: right + 8, y: mix(space.face.y - 8, space.line - 12 * space.unit, grow))
        // Beside the page, the string stays tied to the far edge until the photo reaches its place.
        let edge = space.size.width + space.insets.trailing
        let photoEdge = mix(space.face.x, space.photo.midX, grow) + mix(125 * space.shelf, space.photo.width, grow) / 2
        let split = space.column > 0 ? photoEdge : edge
        let beyond = 1 - ramp(progress, 0.24, 0.38)
        let path = Path { path in
            path.move(to: start)
            var last = start
            for point in points + [end] {
                let slack = (stamps.isEmpty ? 9 : 5) * space.unit * grow
                path.addQuadCurve(to: point, control: CGPoint(x: (last.x + point.x) / 2, y: (last.y + point.y) / 2 + slack))
                last = point
            }
            if space.column > 0 { path.addLine(to: CGPoint(x: edge + 8, y: end.y)) }
        }
        let width = 2 * min(1.3, space.unit)
        return ZStack {
            path.stroke(.black.opacity(0.3), style: StrokeStyle(lineWidth: width, lineCap: .round)).offset(y: 2.5).blur(radius: 1)
            path.stroke(Self.trail.mix(with: Self.twine, by: grow), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        .mask(alignment: .topLeading) {
            // The string ends where the photo does when it shares the screen with the page.
            HStack(spacing: 0) {
                Rectangle().frame(width: split - space.string.lowerBound)
                Rectangle().frame(width: edge - split).opacity(beyond)
            }
            .frame(height: space.size.height + 400)
            .offset(x: space.string.lowerBound, y: -200)
        }
        .opacity(ramp(progress, 0.1, 0.22))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func clips(_ pegs: [Peg]) -> some View {
        let unit = space.unit * (stamps.count == 1 ? 1.1 : 0.95)
        ForEach(pegs.indices, id: \.self) { i in
            RoundedRectangle(cornerRadius: 2)
                .fill(LinearGradient(colors: [Color(red: 0.86, green: 0.68, blue: 0.42), Color(red: 0.74, green: 0.54, blue: 0.28)],
                                     startPoint: .leading, endPoint: .trailing))
                .overlay { Rectangle().fill(Color(white: 0.55)).frame(height: 2) }
                .frame(width: 8 * unit, height: 23 * unit)
                .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
                .rotationEffect(.degrees(pegs[i].angle * (stamps.isEmpty ? 0.6 : 1)), anchor: UnitPoint(x: 0.5, y: 0.25))
                .position(x: pegs[i].point.x, y: pegs[i].point.y + 5.5 * unit)
        }
        .opacity(ramp(progress, 0.26, 0.4))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        if stamps.isEmpty, pegs.count == 2 {
            Text("First stop?")
                .font(.custom("Baskerville", fixedSize: 17 * space.unit))
                .foregroundStyle(Color(red: 0.48, green: 0.29, blue: 0.16))
                .frame(width: 112 * space.unit, height: 46 * space.unit)
                .background(Color(red: 0.95, green: 0.89, blue: 0.75), in: RoundedRectangle(cornerRadius: 5))
                .overlay(alignment: .top) {
                    Circle().fill(Color(red: 0.43, green: 0.35, blue: 0.23)).frame(width: 6, height: 6).padding(.top, 4)
                }
                .shadow(color: .black.opacity(0.25), radius: 4, y: 3)
                .rotationEffect(.degrees(pegs[0].angle * 0.5), anchor: UnitPoint(x: 0.5, y: -0.2))
                .position(x: (pegs[0].point.x + pegs[1].point.x) / 2,
                          y: (pegs[0].point.y + pegs[1].point.y) / 2 + 36 * space.unit)
                .opacity(ramp(progress, 0.36, 0.48))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Stamps

    @ViewBuilder private func stamp(_ side: ProfileStampSide, pegs: [Peg]) -> some View {
        let rest = space.rest(side)
        let lean: Double = side == .left ? -10 : 11
        let shelfWidth = 100 * space.shelf
        if stamps.indices.contains(side.id), pegs.indices.contains(side.id) {
            let country = stamps[side.id]
            let peg = pegs[side.id]
            let openWidth = (stamps.count == 1 ? 90 : 80) * space.unit * 129 / 108
            let angle = lean + (peg.angle + (stamps.count == 1 ? 0 : side == .left ? -3 : 2) - lean) * Double(grow)
            // Hang from the top edge: swing the center around the peg.
            let drop = openWidth * 64 / 129 + 7 * space.unit
            let turn = angle * .pi / 180
            let hung = CGPoint(x: peg.point.x - sin(turn) * drop, y: peg.point.y + cos(turn) * drop)
            let center = mix(CGPoint(x: rest.x + (side == .left ? -8 : 8) * swell, y: rest.y + 8 * swell), hung, grow)
            // Draw at the size it settles at, so the artwork is sharp at both ends.
            let drawn = isShelf ? shelfWidth : openWidth
            Button.haptic {
                if acceptsTap() { onSelect(side) }
            } label: {
                StampBookArtwork(country: country, index: countries.count { $0.id < country.id }).frame(width: drawn)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(side.title)
            .accessibilityValue(country.name)
            .accessibilityIdentifier("profileStamp_\(side)")
            .id(country.id)
            .transition(reduceMotion ? .identity : .scale(scale: 1.16).combined(with: .opacity))
            .scaleEffect(mix(shelfWidth, openWidth, grow) / drawn)
            .rotationEffect(.degrees(angle))
            .modifier(StampArrival(side: side, appeared: appeared, reduceMotion: reduceMotion))
            .position(center)
        } else {
            ProfileStampPlaceholder(width: shelfWidth)
                .rotationEffect(.degrees(lean))
                .modifier(StampArrival(side: side, appeared: appeared, reduceMotion: reduceMotion))
                .opacity(1 - ramp(progress, 0.06, 0.2))
                .position(rest)
        }
    }
}

private struct StampArrival: ViewModifier {
    let side: ProfileStampSide
    let appeared: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(appeared || reduceMotion ? 1 : 1.25)
            .opacity(appeared || reduceMotion ? 1 : 0)
            .animation(reduceMotion ? nil : .bouncy(duration: 0.44).delay(side == .left ? 0.12 : 0.25), value: appeared)
    }
}

/// A photo that fills the screen should not flash when touched to scroll.
private struct SteadyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
