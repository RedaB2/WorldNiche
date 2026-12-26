import CoreGraphics

/// The replay is composed on a 393 by 852 page, then fitted to any screen or
/// video. A wide screen puts the globe on the left and the story on the right.
nonisolated struct ReplayLayout: Sendable, Equatable {
    let size: CGSize
    let wide: Bool
    /// Points per page unit.
    let unit: CGFloat
    /// Top left corner of the page.
    let origin: CGPoint

    init(_ size: CGSize) {
        self.size = size
        wide = size.width > size.height * 0.95
        let page = wide ? CGSize(width: 800, height: 600) : CGSize(width: 393, height: 852)
        unit = max(0.1, min(size.width / page.width, size.height / page.height))
        origin = CGPoint(x: (size.width - page.width * unit) / 2, y: (size.height - page.height * unit) / 2)
    }

    /// The visible area in page units. It can extend past the page.
    var bounds: CGRect {
        CGRect(x: -origin.x / unit, y: -origin.y / unit, width: size.width / unit, height: size.height / unit)
    }

    var story: CGFloat { wide ? 596 : 196.5 }
    var half: CGFloat { wide ? 180 : 176 }
    func globe(finale: Double) -> CGPoint {
        wide ? CGPoint(x: 232, y: 300) : CGPoint(x: 196.5, y: 372 - 40 * finale)
    }
    /// Radius against the one the camera was designed for.
    var zoom: CGFloat { wide ? 1.12 : 1 }
    /// A short screen has Skip where the bars would be, so they move to the bottom.
    var bars: CGFloat { wide ? 30 : unit < 0.92 ? 828 : 60 }
    /// A wide screen has Skip on the same line.
    var barHalf: CGFloat { wide ? 136 : 176 }
    var year: CGFloat { wide ? 84 : 112 }
    var mark: CGFloat { wide ? 136 : 163 }
    var photo: CGFloat { wide ? 262 : 556 }
    var caption: CGFloat { wide ? 398 : 708 }
    var shelf: CGFloat { wide ? 512 : 798 }
    // Leave extra space for the controls on a phone held sideways.
    private var short: Bool { wide && size.height < 480 }
    var brand: CGFloat { wide ? (short ? 42 : 58) : 82 }
    var title: CGFloat { wide ? (short ? 96 : 122) : 136 }
    var fan: CGFloat { wide ? (short ? 216 : 256) : 508 }
    var stats: CGFloat { wide ? (short ? 332 : 372) : 632 }
    /// Below everything that is drawn at the end. The buttons go here.
    var actions: CGRect {
        let page = wide ? CGRect(x: 416, y: short ? 372 : 420, width: 360, height: 172) : CGRect(x: 20, y: 672, width: 353, height: 172)
        // Text keeps its size on a phone held sideways, so it needs more of the page.
        let center = origin.x + page.midX * unit
        let width = max(page.width * unit, min(353, (size.width - center - 16) * 2))
        return CGRect(x: center - width / 2, y: origin.y + page.minY * unit,
                      width: width, height: size.height - origin.y - page.minY * unit)
    }
}
