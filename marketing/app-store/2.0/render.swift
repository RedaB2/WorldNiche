import AppKit
import Foundation

// Run from the repository root. The original, full-screen PNGs stay untouched.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let directory = root.appendingPathComponent("marketing/app-store/2.0")
let logoURL = root.appendingPathComponent("apps/ios/WorldNiche/Assets.xcassets/AppLogo.imageset/AppLogo.png")
let logo = NSImage(contentsOf: logoURL)!

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

struct Palette {
    let ground, ink, accent: NSColor
    init(_ ground: Int, _ ink: Int, _ accent: Int) {
        self.ground = color(ground)
        self.ink = color(ink)
        self.accent = color(accent)
    }

    // Passport Studio inks, with a lighter sage taken from the globe.
    static let pine = Palette(0x103E36, 0xFFF2D9, 0xF9CF86)
    static let paper = Palette(0xFBF1D9, 0x153F37, 0x993F29)
    static let clay = Palette(0x913F2D, 0xFFF1D5, 0xFFD482)
    static let dusk = Palette(0x222F4E, 0xFFF1D5, 0xF4AE94)
    static let sage = Palette(0xDDE9D7, 0x143C34, 0x245E4C)
}

struct Poster {
    let file, lead, emphasis: String
    let palette: Palette
    init(_ file: String, _ lead: String, _ emphasis: String, _ palette: Palette) {
        self.file = file
        self.lead = lead
        self.emphasis = emphasis
        self.palette = palette
    }
}

let posters = [
    Poster("01-passport", "Every trip", "on one map.", .pine),
    Poster("02-journal", "Keep a private", "travel journal.", .paper),
    Poster("03-explore", "Spin", "the globe.", .sage),
    Poster("04-rank", "Rank your", "favorite places.", .clay),
    Poster("05-picks", "Find your", "next trip.", .pine),
    Poster("06-postcard", "Turn trips", "into postcards.", .paper),
    Poster("07-friends", "Compare stamps", "with friends.", .dusk),
    Poster("08-quiz", "Guess", "the country.", .sage)
]

enum Display: String, CaseIterable {
    case iphone, duo, ipad
    var sourceSize: CGSize {
        self == .duo ? CGSize(width: 2853, height: 2007) : canvas
    }
    var canvas: CGSize {
        switch self {
        case .iphone: CGSize(width: 1320, height: 2868)
        case .duo: CGSize(width: 2034, height: 1398)
        case .ipad: CGSize(width: 2064, height: 2752)
        }
    }
    func screen(for poster: Poster) -> CGRect {
        // The friend sheet ends halfway down iPad. Let the blank lower bezel
        // fall beyond the print edge while keeping the whole list visible.
        if self == .ipad && poster.file == "07-friends" {
            let width: CGFloat = 1856
            return CGRect(x: (canvas.width - width) / 2, y: 959, width: width,
                          height: width * sourceSize.height / sourceSize.width)
        }
        let width: CGFloat = self == .iphone ? 1008 : self == .duo ? 1550 : 1674
        let height = width * sourceSize.height / sourceSize.width
        let bottom: CGFloat = self == .iphone ? 102 : self == .duo ? 56 : 94
        return CGRect(x: (canvas.width - width) / 2, y: canvas.height - height - bottom,
                      width: width, height: height)
    }
}

// Contour lines echo the engraved edges of native Passport prints.
func engraving(in area: CGRect, color: NSColor) {
    NSGraphicsContext.saveGraphicsState()
    let cg = NSGraphicsContext.current!.cgContext
    cg.scaleBy(x: area.width, y: area.height)
    color.withAlphaComponent(0.13).setStroke()
    for i in 0..<31 {
        let d = CGFloat(i) / 30
        let path = NSBezierPath()
        path.move(to: CGPoint(x: -0.1, y: 0.36 + d * 0.36))
        path.curve(to: CGPoint(x: 1.1, y: 0.76 - d * 0.51),
                   controlPoint1: CGPoint(x: 0.28, y: 0.02 + d * 1.08),
                   controlPoint2: CGPoint(x: 0.73, y: 1.29 - d * 0.73))
        path.lineWidth = 1.7 / area.width
        path.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
}

func crest(at center: CGPoint, width: CGFloat, ink: NSColor) {
    let cg = NSGraphicsContext.current!.cgContext
    let h = width * logo.size.height / logo.size.width
    let rect = CGRect(x: center.x - width / 2, y: center.y - h / 2, width: width, height: h)
    cg.beginTransparencyLayer(auxiliaryInfo: nil)
    logo.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    ink.setFill()
    rect.fill(using: .sourceIn)
    cg.endTransparencyLayer()
    for sign: CGFloat in [-1, 1] {
        let point = CGPoint(x: center.x + sign * width * 1.87, y: center.y)
        let line = NSBezierPath()
        line.move(to: point)
        line.line(to: CGPoint(x: center.x + sign * width * 0.68, y: center.y))
        line.lineWidth = 2
        ink.withAlphaComponent(0.74).setStroke()
        line.stroke()
        let star = NSBezierPath()
        let r = width * 0.073
        star.move(to: CGPoint(x: point.x, y: point.y - r))
        for (x, y) in [(0.3, -0.3), (1.0, 0.0), (0.3, 0.3), (0.0, 1.0),
                       (-0.3, 0.3), (-1.0, 0.0), (-0.3, -0.3)] {
            star.line(to: CGPoint(x: point.x + x * r, y: point.y + y * r))
        }
        star.close()
        ink.setFill()
        star.fill()
    }
}

func title(_ poster: Poster, display: Display) {
    let midX = display.canvas.width / 2
    let twoLines = display == .iphone || display.screen(for: poster).maxY > display.canvas.height
    let size: CGFloat
    let midY: CGFloat
    switch display {
    case .iphone:
        size = 149
        midY = 354
        crest(at: CGPoint(x: midX, y: 111), width: 127, ink: poster.palette.accent)
    case .ipad:
        size = twoLines ? 218 : 132
        midY = twoLines ? 535 : 255
        crest(at: CGPoint(x: midX, y: twoLines ? 182 : 103), width: twoLines ? 200 : 124, ink: poster.palette.accent)
    case .duo:
        size = 98
        midY = 117
    }
    func type(_ words: String, accent: Bool, size: CGFloat) -> NSAttributedString {
        let descriptor = NSFont.systemFont(ofSize: size, weight: .medium).fontDescriptor.withDesign(.serif)!
        let font = NSFont(descriptor: accent ? descriptor.withSymbolicTraits(.italic) : descriptor, size: size)!
        return NSAttributedString(string: words, attributes: [
            .font: font, .foregroundColor: accent ? poster.palette.accent : poster.palette.ink, .kern: -size * 0.021
        ])
    }
    func lines(_ size: CGFloat) -> [NSAttributedString] {
        let first = type(poster.lead + (twoLines ? "" : " "), accent: false, size: size)
        let second = type(poster.emphasis, accent: true, size: size)
        if twoLines { return [first, second] }
        let both = NSMutableAttributedString(attributedString: first)
        both.append(second)
        return [both]
    }
    let widest = lines(size).map { $0.size().width }.max()!
    let fitted = min(size, size * display.canvas.width * 0.885 / widest)
    let rows = lines(fitted)
    for (i, row) in rows.enumerated() {
        let cy = midY + (twoLines ? (CGFloat(i) - 0.5) * fitted * 1.01 : 0)
        row.draw(at: CGPoint(x: midX - row.size().width / 2, y: cy - row.size().height / 2))
    }
}

func frame(_ image: NSImage, display: Display, poster: Poster) {
    let screen = display.screen(for: poster)
    let radius: CGFloat = display == .iphone ? 141 : display == .duo ? 87 : 36
    let rim: CGFloat = display == .iphone ? 20 : display == .duo ? 16 : 24
    let edge = NSBezierPath(roundedRect: screen.insetBy(dx: -rim, dy: -rim),
                            xRadius: radius + rim, yRadius: radius + rim)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.29)
    shadow.shadowBlurRadius = 42
    shadow.shadowOffset = CGSize(width: 0, height: -19)
    shadow.set()
    color(0x161B1A).setFill()
    edge.fill()
    NSGraphicsContext.restoreGraphicsState()
    color(0x989787).setStroke()
    edge.lineWidth = 3
    edge.stroke()
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: screen, xRadius: radius, yRadius: radius).addClip()
    image.draw(in: screen, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
               hints: [.interpolation: NSImageInterpolation.high])
    NSGraphicsContext.restoreGraphicsState()
}

func render(_ poster: Poster, on display: Display) throws {
    let input = directory.appendingPathComponent("source/\(display.rawValue)/\(poster.file).png")
    let folder = directory.appendingPathComponent("en-US/\(display.rawValue)/screenshots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard let image = NSImage(contentsOf: input), let rep = image.representations.first,
          CGSize(width: rep.pixelsWide, height: rep.pixelsHigh) == display.sourceSize else {
        fatalError("Missing capture or unexpected display size at \(input.path)")
    }
    let area = CGRect(origin: .zero, size: display.canvas)
    let cg = CGContext(data: nil, width: Int(area.width), height: Int(area.height),
                       bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    cg.translateBy(x: 0, y: area.height)
    cg.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    poster.palette.ground.setFill()
    area.fill()
    engraving(in: area, color: poster.palette.accent)
    title(poster, display: display)
    frame(image, display: display, poster: poster)
    NSGraphicsContext.restoreGraphicsState()
    let output = folder.appendingPathComponent(input.lastPathComponent)
    let bitmap = NSBitmapImageRep(cgImage: cg.makeImage()!)
    try bitmap.representation(using: .png, properties: [:])!.write(to: output, options: .atomic)
    print("Rendered \(display.rawValue) \(poster.file)")
}

for display in Display.allCases {
    for poster in posters {
        try autoreleasepool { try render(poster, on: display) }
    }
}
