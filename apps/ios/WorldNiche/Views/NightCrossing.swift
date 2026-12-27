import SwiftUI
import UIKit

enum Crossing {
    static let cream = Color(red: 1, green: 0.98, blue: 0.91)
    static let gold = Color(red: 1, green: 0.85, blue: 0.55)
    static let muted = Color(red: 0.75, green: 0.84, blue: 0.79)
    static let glass = Color(red: 0.1, green: 0.24, blue: 0.22)
    static let ink = Color(red: 0.09, green: 0.23, blue: 0.19)
    static let clay = Color(red: 0.69, green: 0.24, blue: 0.10)
    static let paper = Color(red: 1, green: 0.97, blue: 0.89)
}

struct CrossingSky: View {
    var body: some View {
        Canvas { context, size in
            // The same constellations stay in place as the selected country changes.
            var seed: UInt64 = 157
            func random() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1
                return CGFloat(seed >> 32) / CGFloat(UInt32.max)
            }
            for index in 0..<Int(size.width * size.height / 1950) {
                let center = CGPoint(x: random() * size.width, y: random() * size.height)
                let radius = 0.4 + random() * 0.9
                var star = Path()
                if index.isMultiple(of: 22) {
                    for step in 0..<8 {
                        let length = step.isMultiple(of: 2) ? radius * 5.5 : radius * 1.8
                        let angle = CGFloat(step) * .pi / 4
                        let point = CGPoint(x: center.x + cos(angle) * length * 0.7, y: center.y + sin(angle) * length)
                        if step == 0 { star.move(to: point) } else { star.addLine(to: point) }
                    }
                    star.closeSubpath()
                } else {
                    star.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                               width: radius * 2, height: radius * 2))
                }
                context.fill(star, with: .color(Crossing.gold.opacity(0.22 + 0.5 * random())))
            }
        }
        .background {
            GeometryReader { proxy in
                RadialGradient(colors: [Color(red: 0.16, green: 0.33, blue: 0.30),
                                        Color(red: 0.06, green: 0.19, blue: 0.18),
                                        Color(red: 0.04, green: 0.14, blue: 0.15)],
                               center: UnitPoint(x: 0.46, y: 0.6), startRadius: 0,
                               endRadius: max(proxy.size.width, proxy.size.height) * 0.68)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CrossingControl: View {
    let icon: String
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: icon).font(.system(size: 17, weight: .medium))
            .frame(width: size, height: size)
            .foregroundStyle(Crossing.cream)
            .background(Crossing.glass, in: Circle())
            .overlay(Circle().strokeBorder(Crossing.muted.opacity(0.35)))
            .contentShape(Circle())
    }
}

/// The plane and its dotted route, drawn over the globe in the same view so
/// both always share one size, position and frame.
final class CrossingFlightView: UIView {
    private let route = CAShapeLayer()
    private let shadow = CALayer()
    private let plane = CALayer()
    private var heading: CGFloat = 0
    private static let gold = UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 1)
    private static let ink = UIColor(red: 0.05, green: 0.15, blue: 0.14, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        route.fillColor = nil
        route.strokeColor = Self.gold.cgColor
        route.lineWidth = 1.7
        route.lineCap = .round
        route.lineJoin = .round
        route.lineDashPattern = [2, 6]
        let gold = Self.symbol(Self.gold, outline: Self.ink), dark = Self.symbol(.black, outline: nil)
        for (layer, image) in [(shadow, dark), (plane, gold)] {
            layer.contents = image.cgImage
            layer.contentsScale = image.scale
            layer.bounds = CGRect(origin: .zero, size: image.size)
        }
        for layer in [route, shadow, plane] { self.layer.addSublayer(layer) }
        clear()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func clear() {
        for layer in [route, shadow, plane] { layer.isHidden = true }
    }

    /// `points` run backward from the plane. The dashes are measured from the
    /// plane too, which keeps them from flickering while the ground moves fast.
    func show(_ points: [CGPoint], width: CGFloat, lift: CGFloat, opacity: CGFloat) {
        guard let position = points.first else { return clear() }
        let gap = width * 0.7 + 3
        let path = CGMutablePath()
        var covered: CGFloat = 0
        var tail = position
        for (near, far) in zip(points, points.dropFirst()) {
            let length = hypot(far.x - near.x, far.y - near.y)
            if covered < gap {
                let fraction = length > 0 ? min(1, (gap - covered) / length) : 1
                tail = CGPoint(x: near.x + (far.x - near.x) * fraction, y: near.y + (far.y - near.y) * fraction)
                if covered + length >= gap {
                    path.move(to: tail)
                    path.addLine(to: far)
                }
            } else {
                path.addLine(to: far)
            }
            covered += length
        }
        // A new plane has no route behind it yet. Turn gradually as one appears.
        let direction = atan2(position.y - tail.y, position.x - tail.x)
        let weight = min(1, covered / gap)
        let angle = heading + (direction - heading).remainder(dividingBy: 2 * .pi) * weight

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [route, shadow, plane] { layer.isHidden = false }
        route.path = path
        route.opacity = Float(opacity)
        let scale = width / Self.pointSize
        let turned = CGAffineTransform(rotationAngle: angle).scaledBy(x: scale, y: scale)
        plane.position = position
        plane.setAffineTransform(turned)
        plane.opacity = Float(opacity)
        shadow.position = CGPoint(x: position.x + 2 * lift, y: position.y + 1 + 8 * lift)
        shadow.setAffineTransform(turned)
        shadow.opacity = Float(opacity * 0.34)
        CATransaction.commit()
        if weight == 1 { heading = angle }
    }

    /// Call when a plane appears without continuing from one already on screen.
    func resetHeading() { heading = 0 }

    private static let pointSize: CGFloat = 40

    private static func symbol(_ color: UIColor, outline: UIColor?) -> UIImage {
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize)
        guard let image = UIImage(systemName: "airplane", withConfiguration: configuration) else { return UIImage() }
        let inset: CGFloat = 4
        let size = CGSize(width: image.size.width + 2 * inset, height: image.size.height + 2 * inset)
        return UIGraphicsImageRenderer(size: size).image { _ in
            if let outline {
                // Keeps the plane legible when it parks on its gold country.
                let edge = image.withTintColor(outline, renderingMode: .alwaysOriginal)
                for step in 0..<16 {
                    let angle = CGFloat(step) * .pi / 8
                    edge.draw(at: CGPoint(x: inset + 3 * cos(angle), y: inset + 3 * sin(angle)))
                }
            }
            image.withTintColor(color, renderingMode: .alwaysOriginal).draw(at: CGPoint(x: inset, y: inset))
        }
    }
}

struct QuizTicket: View {
    @Environment(\.dynamicTypeSize) private var type
    var quiz: DailyQuizStore
    var play: () -> Void
    var streak: () -> Void
    private var stub: CGFloat { type.isAccessibilitySize ? 54 : 88 }
    private var inset: CGFloat { type.isAccessibilitySize ? 15 : 21 }

    private var flight: String {
        let index = QuizQuestion.edition.keys.sorted().firstIndex(of: quiz.day)
        let number = index.map { $0 + 1 } ?? QuizClock.calendar.ordinality(of: .day, in: .year, for: quiz.now) ?? 1
        return String(format: "WN %03d", number)
    }

    var body: some View {
        Button.haptic(action: play) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text(flight)
                    Image(systemName: "airplane")
                    Text(quiz.now.formatted(Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day()).uppercased())
                }
                .scaledFont(size: 10, weight: .semibold, design: .monospaced)
                .tracking(1.4)
                .foregroundStyle(Color(red: 0.55, green: 0.29, blue: 0.15))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                Text(quiz.today == nil ? "Daily quiz" : "Quiz result")
                    .scaledFont(size: 28, weight: .semibold, design: .serif).tracking(-0.8)
                    .minimumScaleFactor(0.75)
                streakLabel.hidden()
            }
            .multilineTextAlignment(.leading)
            .padding(.leading, inset).padding(.trailing, stub + 10)
            .padding(.top, 18).padding(.bottom, 8)
            .frame(maxWidth: .infinity, minHeight: 125, alignment: .leading)
            .background(Crossing.paper)
            .overlay(alignment: .trailing) {
                VStack(spacing: 14) {
                    Canvas { context, size in
                        var x: CGFloat = 0
                        for width in [2, 1, 4, 1, 2, 1, 1, 2, 4, 1, 3, 1, 2, 1, 3, 1] {
                            context.fill(Path(CGRect(x: x, y: 0, width: CGFloat(width), height: size.height)), with: .color(Crossing.ink))
                            x += CGFloat(width + (width % 3) + 1)
                        }
                    }.frame(width: min(60, stub - 16), height: 38).clipped()
                    Image(systemName: "arrow.right").font(.system(size: 20))
                }
                .frame(width: stub).frame(maxHeight: .infinity)
                .background(Color(red: 1, green: 0.87, blue: 0.59))
                .overlay(alignment: .leading) {
                    Canvas { context, size in
                        var line = Path()
                        line.move(to: .zero)
                        line.addLine(to: CGPoint(x: 0, y: size.height))
                        context.stroke(line, with: .color(Crossing.clay), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                    }.frame(width: 2)
                }
            }
            .foregroundStyle(Crossing.ink)
            .mask {
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size)
                    context.fill(Path(roundedRect: rect, cornerRadius: 17), with: .color(.white))
                    context.blendMode = .destinationOut
                    for y in [CGFloat.zero, size.height] {
                        context.fill(Path(ellipseIn: CGRect(x: size.width - stub - 8, y: y - 8, width: 16, height: 16)),
                                     with: .color(.black))
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(quiz.today == nil ? "Daily quiz" : "Today’s quiz result")
        .accessibilityIdentifier(quiz.today == nil ? "dailyQuiz" : "quizResult")
        .overlay(alignment: .bottomLeading) {
            Button.haptic(action: streak) {
                streakLabel.padding(.horizontal, inset).contentShape(Rectangle())
            }
            .padding(.trailing, stub).padding(.bottom, 8)
            .accessibilityLabel("\(quiz.streak)-day streak")
            .accessibilityIdentifier("quizStreak")
        }
        .buttonStyle(.plain)
    }

    private var streakLabel: some View {
        Label("\(quiz.streak)-day streak", systemImage: "flame.fill")
            .scaledFont(size: 14, weight: .semibold)
            .foregroundStyle(Crossing.clay)
            .frame(minHeight: 44)
    }
}
