import SwiftUI

/// Five stars to tap or slide across. Tapping the current rating clears it.
struct CountryStars: View {
    static let note: LocalizedStringKey = "Your stars count toward the average, never with your name."

    let stars: Int?
    let choose: (Int?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .title) private var star: CGFloat = 34
    @State private var preview: Int?
    @State private var width: CGFloat = 0
    @State private var pops = 0
    @FocusState private var focused: Bool

    var body: some View {
        let shown = preview ?? stars ?? 0
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { value in
                Image(systemName: value <= shown ? "star.fill" : "star")
                    .font(.system(size: min(star, 52) * 0.82, weight: .medium))
                    .keyframeAnimator(initialValue: 1.0, trigger: value <= shown ? pops : 0) { view, scale in
                        view.scaleEffect(scale)
                    } keyframes: { _ in
                        // A keyframe of no length at all has no scale either.
                        LinearKeyframe(1, duration: reduceMotion ? 0.01 : 0.01 + Double(value - 1) * 0.038)
                        SpringKeyframe(reduceMotion ? 1 : 1.32, duration: 0.14, spring: .snappy)
                        SpringKeyframe(1, duration: 0.3, spring: .bouncy)
                    }
                    .frame(maxWidth: min(star, 52) * 1.5, minHeight: 48)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(Palette.clay)
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(SidewaysPan { state, x in
            switch state {
            case .began, .changed:
                let next = position(x)
                if next != preview { preview = next }
            case .ended:
                guard let chosen = preview else { return }
                preview = nil
                if chosen != stars { commit(chosen) }
            // Also runs when the system takes the touch away.
            default: preview = nil
            }
        })
        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
            let value = position(tap.location.x)
            commit(value == stars ? nil : value)
        })
        .sensoryFeedback(.selection, trigger: preview) { _, new in new != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: pops)
        .focusable(interactions: .edit)
        .focused($focused)
        .onKeyPress(keys: ["1", "2", "3", "4", "5"]) { press in commit(Int(press.characters)); return .handled }
        .onKeyPress(.upArrow) { step(1) }
        .onKeyPress(.downArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(direction == .rightToLeft ? -1 : 1) }
        .onKeyPress(.leftArrow) { step(direction == .rightToLeft ? 1 : -1) }
        .onKeyPress(.delete) { commit(nil); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your stars")
        .accessibilityValue(stars.map(Self.spoken) ?? "Not rated yet")
        .accessibilityAdjustableAction { change in
            switch change {
            case .increment: _ = step(1)
            case .decrement: _ = step(-1)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Clear stars") { commit(nil) }
        .accessibilityIdentifier("countryStars")
    }

    static func spoken(_ stars: Int) -> String { stars == 1 ? "1 star" : "\(stars) stars" }

    private func position(_ x: CGFloat) -> Int {
        guard width > 0 else { return 1 }
        let place = min(5, max(1, Int(x / (width / 5)) + 1))
        return direction == .rightToLeft ? 6 - place : place
    }

    private func step(_ change: Int) -> KeyPress.Result {
        let next = (stars ?? 0) + change
        guard (0...5).contains(next) else { return .handled }
        commit(next == 0 ? nil : next)
        return .handled
    }

    private func commit(_ value: Int?) {
        guard value != stars else { return }
        pops += 1
        choose(value)
    }
}

/// Slides across the stars. Up and down belong to the page, even when the
/// finger starts here, so this never begins for a vertical move.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let moved: (UIGestureRecognizer.State, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        moved(pan.state, context.converter.localLocation.x)
    }
}

/// A short line of filled stars that names a level.
struct StarLevel: View {
    let stars: Int
    var size: CGFloat = 12.5

    var body: some View {
        HStack(spacing: 1.5) {
            ForEach(0..<stars, id: \.self) { _ in Image(systemName: "star.fill").accessibilityHidden(true) }
        }
        .scaledFont(size: size)
        .foregroundStyle(Palette.clay)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CountryStars.spoken(stars))
    }
}

/// "4.8 average from 312 travelers", or nothing at all.
struct CountryAverage: View {
    let rating: CountryRating

    var body: some View {
        Text("\(Text(rating.rating, format: .number.precision(.fractionLength(1))).fontWeight(.semibold)) average from \(rating.count.formatted()) travelers")
            .accessibilityIdentifier("countryAverage")
    }
}
