import SwiftUI
import UIKit

/// One stamp on the strings. Only the stamp itself redraws while it moves.
@MainActor @Observable
final class JournalHanger: Identifiable {
    struct Pose: Equatable { var x = 0.0, y = 0.0, angle = 0.0 }

    let id: String
    fileprivate(set) var pose = Pose()
    fileprivate(set) var isLifted = false
    /// In front of its neighbors until it has landed.
    fileprivate(set) var isRaised = false
    fileprivate(set) var isLoose = false
    @ObservationIgnored fileprivate var row = 0
    @ObservationIgnored fileprivate var x = SpringFollower(stiffness: 120, damping: 17)
    @ObservationIgnored fileprivate var y = SpringFollower(stiffness: 150, damping: 19)
    @ObservationIgnored fileprivate var angle = SpringFollower(stiffness: 60, damping: 3.4)
    @ObservationIgnored fileprivate var speed = 0.0
    @ObservationIgnored fileprivate var isMoving = false

    fileprivate init(_ id: String) { self.id = id }

    fileprivate func settle() {
        x.jump(to: x.target)
        y.jump(to: y.target)
        angle.jump(to: angle.target)
        speed = 0
        isMoving = false
        show(Pose(x: x.target, y: y.target, angle: angle.target))
    }

    fileprivate func show(_ next: Pose) { if next != pose { pose = next } }
}

/// One string, or the loose area at the bottom.
@MainActor @Observable
final class JournalRow: Identifiable {
    let id: Int
    let level: Int
    let line: Int
    fileprivate(set) var y = 0.0
    /// The string passes through these, measured from the row's own top.
    fileprivate(set) var points: [CGPoint] = []
    fileprivate(set) var isTarget = false
    @ObservationIgnored fileprivate var follower = SpringFollower(stiffness: 150, damping: 19)
    @ObservationIgnored fileprivate var members: [JournalHanger] = []

    fileprivate init(_ row: JournalStrings.Row) {
        id = row.id
        level = row.level
        line = row.line
        y = row.y
        follower.jump(to: row.y)
    }
}

/// Moves the stamps. It runs only while something on screen is moving, and a
/// drag reaches just the stamps that make room, never the whole page.
@MainActor @Observable
final class JournalLine: NSObject {
    private(set) var rows: [JournalRow] = []
    private(set) var hangers: [JournalHanger] = []
    private(set) var height: CGFloat = 0
    private(set) var isDragging = false
    /// The level a carried stamp would land on.
    private(set) var targetLevel: Int?
    private(set) var lifts = 0
    private(set) var crossings = 0
    private(set) var landings = 0

    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored var isEnabled = true
    /// Returns whether the new place was accepted. The stamp goes back otherwise.
    @ObservationIgnored var drop: (String, JournalStrings.Place) -> Bool = { _, _ in false }
    @ObservationIgnored private(set) var lastDrag = Date.distantPast

    @ObservationIgnored private var strings = JournalStrings(levels: [], space: .init(width: 1, usable: 1))
    @ObservationIgnored private var levels: [[String]] = []
    @ObservationIgnored private var space = JournalStrings.Space(width: 0, usable: 0)
    @ObservationIgnored private var all: [String: JournalHanger] = [:]
    @ObservationIgnored private var allRows: [Int: JournalRow] = [:]
    @ObservationIgnored private var moving: [JournalHanger] = []
    @ObservationIgnored private var lifted: JournalHanger?
    @ObservationIgnored private var place: JournalStrings.Place?
    @ObservationIgnored private var origin: JournalStrings.Place?
    @ObservationIgnored private var grip = CGPoint.zero
    /// Holding a stamp still never moves it, whatever opens up around it.
    @ObservationIgnored private var hasMoved = false
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var time = Date(timeIntervalSinceReferenceDate: 0)
    @ObservationIgnored private var hasAppeared = false
    @ObservationIgnored fileprivate weak var board: UIView?
    @ObservationIgnored fileprivate weak var scroll: UIScrollView?
    @ObservationIgnored fileprivate var hold: StampHold?

    var stamp: CGFloat { space.stamp }

    // MARK: Content

    /// Countries by level, loose ones first. Anything already on screen glides to its new place.
    func update(levels next: [[String]], space nextSpace: JournalStrings.Space) {
        guard nextSpace.width > 0, next != levels || nextSpace != space else { return }
        // Another change or a new screen shape arrived mid-drag. Put the stamp back before moving things.
        cancel()
        let resized = nextSpace != space
        levels = next
        space = nextSpace
        layout(animated: hasAppeared && !resized)
    }

    func appear() {
        guard !hasAppeared, !rows.isEmpty else { return }
        hasAppeared = true
        guard !reduceMotion else { return }
        let now = clock()
        for (index, hanger) in hangers.enumerated() where !hanger.isLoose {
            hanger.angle.push((index % 2 == 0 ? -1 : 1) * Double(35 + min(index, 9) * 6), limit: 120, date: now)
            start(hanger)
        }
    }

    /// Leave nothing in the air when the page goes away.
    func rest() {
        cancel()
        stop()
        for hanger in moving { hanger.settle() }
        moving = []
        for row in allRows.values { land(row) }
    }

    /// A tap that ends a drag is not a tap.
    var acceptsTap: Bool { !isDragging && clock().timeIntervalSince(lastDrag) > 0.3 }

    /// Called when a rating moved this stamp from the country page.
    func celebrate(_ id: String) {
        guard let hanger = all[id] else { return }
        raise(hanger)
        guard !reduceMotion, hasAppeared else { return }
        hanger.angle.push(160, limit: 220, date: clock())
        start(hanger)
        bounceNeighbors(of: hanger)
    }

    /// Bring a stamp's string into view, `top` points below the visible top.
    func reveal(_ id: String, below top: CGFloat) {
        guard let scroll, let board, let slot = strings.slots[id] else { return }
        let row = strings.rows[slot.row]
        let origin = board.convert(CGPoint(x: 0, y: row.y), to: scroll).y
        let inset = scroll.adjustedContentInset
        // Leave a string that already shows in full where it is.
        if origin >= scroll.contentOffset.y + inset.top,
           origin + row.height <= scroll.contentOffset.y + scroll.bounds.height - inset.bottom - covered { return }
        let limit = max(-inset.top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(limit, max(-inset.top, origin - inset.top - top))),
                                animated: !reduceMotion)
    }

    // MARK: Layout

    private func layout(animated: Bool, keeping anchor: String? = nil) {
        let previous = strings
        let next = JournalStrings(levels: levels, space: space, lifted: lifted?.id, over: place)
        let now = clock()
        // Strings appear above a lifted stamp. Scroll by the same amount so nothing jumps under the finger.
        if let anchor, let old = previous.slots[anchor] ?? lastSlot(anchor, previous), let new = next.slots[anchor] ?? lastSlot(anchor, next) {
            shift(by: next.rows[new.row].y - previous.rows[old.row].y, growth: next.height - previous.height)
        }
        strings = next
        let animated = animated && !reduceMotion
        var kept: [Int: JournalRow] = [:]
        for row in next.rows {
            let model = allRows[row.id] ?? JournalRow(row)
            if animated { model.follower.aim(at: row.y, date: now) } else { model.follower.jump(to: row.y) }
            model.members = []
            kept[row.id] = model
        }
        allRows = kept
        for (id, slot) in next.slots {
            let known = all[id]
            let hanger = known ?? JournalHanger(id)
            all[id] = hanger
            hanger.row = slot.row
            let loose = next.rows[slot.row].isLoose
            if hanger.isLoose != loose { hanger.isLoose = loose }
            kept[next.rows[slot.row].id]?.members.append(hanger)
            hanger.x.aim(at: slot.x, date: now)
            hanger.y.aim(at: slot.y, date: now)
            hanger.angle.aim(at: slot.angle, date: now)
            if animated, known != nil { start(hanger) } else if hanger !== lifted { hanger.settle() }
        }
        for id in all.keys where next.slots[id] == nil && id != lifted?.id { all[id] = nil }
        moving.removeAll { !$0.isMoving || all[$0.id] == nil }
        for row in kept.values {
            row.members.sort { $0.x.target < $1.x.target }
            if !animated { land(row) } else { trace(row, at: now) }
        }
        if height != next.height { height = next.height }
        showVisible(animated: animated)
        run()
    }

    /// The lifted stamp has no slot. Its place still names a row.
    private func lastSlot(_ id: String, _ strings: JournalStrings) -> JournalStrings.Slot? {
        guard id == lifted?.id || id == landing, let place = place ?? landingPlace else { return nil }
        let line = place.index / strings.space.perString
        guard let row = strings.rows.firstIndex(where: { $0.level == place.level && $0.line == line })
                ?? strings.rows.firstIndex(where: { $0.level == place.level }) else { return nil }
        return .init(row: row, x: 0, y: 0, angle: 0)
    }
    @ObservationIgnored private var landing: String?
    @ObservationIgnored private var landingPlace: JournalStrings.Place?

    private func shift(by distance: CGFloat, growth: CGFloat) {
        guard let scroll, distance != 0 else { return }
        let inset = scroll.adjustedContentInset
        let limit = max(-inset.top, scroll.contentSize.height + growth - scroll.bounds.height + inset.bottom)
        let from = scroll.contentOffset.y, to = min(limit, max(-inset.top, from + distance))
        guard to != from else { return }
        scroll.contentOffset.y = to
        for hanger in all.values {
            hanger.y.shift(by: to - from)
            hanger.show(.init(x: hanger.pose.x, y: hanger.pose.y + to - from, angle: hanger.pose.angle))
        }
        for row in allRows.values {
            row.follower.shift(by: to - from)
            row.y += to - from
        }
    }

    /// Only strings near the screen have views.
    func showVisible(animated: Bool = false) {
        var window: ClosedRange<CGFloat> = -400...1600
        if let scroll, let board, scroll.bounds.height > 0 {
            let seen = board.convert(scroll.bounds, from: scroll)
            window = (seen.minY - 260)...max(seen.minY - 259, seen.maxY + 260)
        }
        var near = Set<Int>()
        for (index, row) in strings.rows.enumerated() where row.y + row.height > window.lowerBound && row.y < window.upperBound {
            near.insert(index)
        }
        let nextRows = strings.rows.indices.filter(near.contains).compactMap { allRows[strings.rows[$0].id] }
        let order = levels.reversed().flatMap { $0 }
        let nextHangers = order.compactMap { all[$0] }.filter {
            $0 === lifted || near.contains($0.row) || $0.isMoving && window.contains($0.pose.y)
        }
        if nextRows.map(\.id) != rows.map(\.id) {
            withAnimation(animated ? .easeOut(duration: 0.22) : nil) { rows = nextRows }
        }
        if nextHangers.map(\.id) != hangers.map(\.id) { hangers = nextHangers }
        // Nobody sees the rest move, so it doesn't.
        for hanger in moving where hanger !== lifted && !near.contains(hanger.row) && !window.contains(hanger.pose.y) {
            hanger.settle()
        }
    }

    // MARK: Motion

    private func clock(_ next: TimeInterval = CACurrentMediaTime()) -> Date {
        time = max(time, Date(timeIntervalSinceReferenceDate: next))
        return time
    }

    private func start(_ hanger: JournalHanger) {
        guard !hanger.isMoving else { return }
        hanger.isMoving = true
        moving.append(hanger)
        run()
    }

    private func run() {
        guard link == nil, !reduceMotion || lifted != nil else { return }
        guard lifted != nil || !moving.isEmpty || allRows.values.contains(where: { !$0.follower.isSettled(at: time) }) else { return }
        let link = CADisplayLink(target: DisplayTarget(self), selector: #selector(DisplayTarget.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let now = clock(link.targetTimestamp)
        if lifted != nil {
            scrollNearEdges(for: link.targetTimestamp - link.timestamp)
            follow(at: now)
        }
        var touched = Set<Int>()
        for hanger in moving where hanger.isMoving {
            let x = hanger.x.state(at: now), y = hanger.y.state(at: now)
            if hanger === lifted, reduceMotion {
                hanger.show(.init(x: hanger.x.target, y: hanger.y.target, angle: 0))
                continue
            }
            // A stamp trails behind the hand and swings past it when the hand stops.
            hanger.angle.push(-(x.velocity - hanger.speed) * 0.1, limit: 420, date: now)
            hanger.speed = x.velocity
            let angle = hanger.angle.state(at: now).position
            hanger.show(.init(x: x.position, y: y.position, angle: min(38, max(-38, angle))))
            if hanger !== lifted { touched.insert(hanger.row) }
            if hanger !== lifted, hanger.x.isSettled(at: now), hanger.y.isSettled(at: now), hanger.angle.isSettled(at: now) {
                hanger.settle()
            }
        }
        moving.removeAll { !$0.isMoving }
        var busy = false
        for (index, row) in strings.rows.enumerated() {
            guard let model = allRows[row.id] else { continue }
            let still = model.follower.isSettled(at: now)
            if !still {
                busy = true
                model.y = model.follower.state(at: now).position
            } else if model.y != row.y { model.y = row.y }
            if !still || touched.contains(index) { trace(model, at: now) }
        }
        if moving.isEmpty, !busy, lifted == nil {
            for index in touched where strings.rows.indices.contains(index) { allRows[strings.rows[index].id].map(land) }
            stop()
            showVisible()
        }
    }

    private func land(_ row: JournalRow) {
        row.follower.jump(to: row.follower.target)
        if row.y != row.follower.target { row.y = row.follower.target }
        trace(row, at: time)
    }

    /// The string gives with each stamp, and ignores one still on its way.
    private func trace(_ row: JournalRow, at date: Date) {
        guard row.level > 0 else { return }
        let end = CGPoint(x: space.width + 8, y: 20)
        var points = [CGPoint(x: -8, y: 26)]
        if row.members.isEmpty { points.append(CGPoint(x: space.width / 2, y: 35)) }
        for hanger in row.members {
            let away = hanger.pose.y - hanger.y.target
            let hung = 1 - min(1, abs(away) / 46)
            let rest = 26 + space.sag(hanger.x.target) * (0.7 + 0.3 * hung)
            points.append(CGPoint(x: min(space.width, max(0, hanger.pose.x)), y: rest + away * hung))
        }
        points.append(end)
        points.sort { $0.x < $1.x }
        if points != row.points { row.points = points }
    }

    private func bounceNeighbors(of hanger: JournalHanger) {
        let id = hanger.id
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(330))
            guard let self, !reduceMotion, let hanger = all[id], hanger !== lifted, !hanger.isLoose,
                  strings.rows.indices.contains(hanger.row) else { return }
            let now = clock()
            for other in allRows[strings.rows[hanger.row].id]?.members ?? [] where other !== hanger {
                let gap = other.x.target - hanger.x.target
                other.angle.push(min(90, max(-90, 9000 / (gap == 0 ? 1 : gap))), limit: 220, date: now)
                other.y.push(60, limit: 160, date: now)
                start(other)
            }
        }
    }

    private func raise(_ hanger: JournalHanger) {
        hanger.isRaised = true
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            if hanger !== lifted { hanger.isRaised = false }
        }
    }

    // MARK: Carrying a stamp

    fileprivate func hanger(at point: CGPoint) -> JournalHanger? {
        let width = space.stamp, height = width * 128 / 108 + 26
        return hangers.reversed().first {
            CGRect(x: $0.pose.x - width / 2, y: $0.pose.y - 12, width: width, height: height).contains(point)
        }
    }

    fileprivate func lift(at point: CGPoint) -> Bool {
        guard isEnabled, lifted == nil, let hanger = hanger(at: point), let slot = strings.slots[hanger.id],
              let index = levels[strings.rows[slot.row].level].firstIndex(of: hanger.id) else { return false }
        let now = clock()
        grip = CGPoint(x: hanger.pose.x - point.x, y: hanger.pose.y - point.y)
        lifted = hanger
        hasMoved = false
        place = .init(level: strings.rows[slot.row].level, index: index)
        origin = place
        hanger.isLifted = true
        hanger.isRaised = true
        hanger.isLoose = false
        hanger.x.tune(stiffness: 600, damping: 44, date: now)
        hanger.y.tune(stiffness: 600, damping: 44, date: now)
        hanger.angle.aim(at: 0, date: now)
        isDragging = true
        targetLevel = place?.level
        lifts += 1
        start(hanger)
        layout(animated: true, keeping: hanger.id)
        mark()
        return true
    }

    /// Reads the finger on each frame, so the stamp stays with it while the page scrolls.
    private func follow(at now: Date) {
        guard let lifted, let hold, let board else { return }
        let finger = hold.location(in: board)
        lifted.x.aim(at: finger.x + grip.x, date: now)
        lifted.y.aim(at: finger.y + grip.y, date: now)
        start(lifted)
        if !hasMoved {
            let point = hold.location(in: nil)
            hasMoved = hypot(point.x - hold.start.x, point.y - hold.start.y) > 12
        }
        guard hasMoved, let next = strings.place(at: CGPoint(x: finger.x + grip.x, y: finger.y + grip.y)), next != place else { return }
        let crossed = next.level != place?.level
        place = next
        if crossed {
            targetLevel = next.level
            crossings += 1
        }
        layout(animated: true)
        mark()
    }

    private func mark() {
        let line = place.map { $0.level * 100 + $0.index / space.perString }
        for row in allRows.values where row.isTarget != (row.id == line) { row.isTarget = row.id == line }
    }

    private func scrollNearEdges(for frame: TimeInterval) {
        guard hasMoved, let scroll, let hold else { return }
        let inset = scroll.adjustedContentInset
        let y = hold.location(in: scroll).y - scroll.contentOffset.y
        let top = inset.top + 90 - y, bottom = y - (scroll.bounds.height - inset.bottom - covered - 90)
        let pull = top > 0 ? -min(1, top / 90) : bottom > 0 ? min(1, bottom / 90) : 0
        guard pull != 0 else { return }
        let limit = max(-inset.top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
        let next = min(limit, max(-inset.top, scroll.contentOffset.y + pull * abs(pull) * 900 * min(0.05, frame)))
        if next != scroll.contentOffset.y { scroll.contentOffset.y = next }
    }

    /// Height hidden by the country page, so a stamp can still scroll the rest.
    @ObservationIgnored var covered: CGFloat = 0

    fileprivate func finish() {
        guard let hanger = lifted, let target = place else { return }
        follow(at: clock())
        let final = place ?? target
        release(hanger)
        landing = hanger.id
        landingPlace = final
        let before = levels
        let accepted = final != origin && drop(hanger.id, final)
        // The journal publishes its new order right away. If nothing moved, hang it back.
        if levels == before { layout(animated: true, keeping: hanger.id) }
        landing = nil
        landingPlace = nil
        landings += 1
        if accepted { bounceNeighbors(of: hanger) }
    }

    /// A lost gesture, a sheet or another edit returns the stamp to its own peg.
    func cancel() {
        guard let hanger = lifted else { return }
        release(hanger)
        // Ends a touch that is still down.
        hold?.isEnabled = false
        hold?.isEnabled = true
        landing = hanger.id
        landingPlace = origin
        layout(animated: true, keeping: hanger.id)
        landing = nil
        landingPlace = nil
    }

    private func release(_ hanger: JournalHanger) {
        let now = clock()
        lifted = nil
        place = nil
        lastDrag = now
        hanger.isLifted = false
        hanger.x.tune(stiffness: 120, damping: 17, date: now)
        hanger.y.tune(stiffness: 150, damping: 19, date: now)
        isDragging = false
        targetLevel = nil
        mark()
        raise(hanger)
    }

    /// Publish a new order that came from our own drop, keeping the landing string still.
    func accept(levels next: [[String]]) {
        guard next != levels else { return }
        levels = next
        layout(animated: true, keeping: landing)
    }
}

/// CADisplayLink holds its target. This keeps it from holding the page.
@MainActor
private final class DisplayTarget: NSObject {
    private weak var line: JournalLine?
    init(_ line: JournalLine) { self.line = line }

    @objc func tick(_ link: CADisplayLink) {
        guard let line else { link.invalidate(); return }
        line.tick(link)
    }
}

/// Finds the page's scroll view and adds the hold that lifts a stamp. A quick
/// swipe still scrolls, because the hold fails as soon as the finger moves.
struct JournalHold: UIViewRepresentable {
    let line: JournalLine

    func makeUIView(context: Context) -> Board { Board(line: line) }
    func updateUIView(_ view: Board, context: Context) {}
    static func dismantleUIView(_ view: Board, coordinator: ()) { view.detach() }

    final class Board: UIView, UIGestureRecognizerDelegate {
        private let line: JournalLine
        private lazy var hold = StampHold(target: self, action: #selector(held))

        init(line: JournalLine) {
            self.line = line
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            hold.delegate = self
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { line.cancel(); return }
            var view = superview
            while let next = view, !(next is UIScrollView) { view = next.superview }
            guard let scroll = view as? UIScrollView, line.scroll !== scroll || line.hold !== hold else { return }
            detach()
            scroll.addGestureRecognizer(hold)
            line.scroll = scroll
            line.board = self
            line.hold = hold
            line.showVisible()
        }

        func detach() {
            hold.view?.removeGestureRecognizer(hold)
            if line.hold === hold { line.hold = nil }
        }

        @objc private func held() {
            switch hold.state {
            case .began:
                if !line.lift(at: convert(hold.start, from: nil)) {
                    hold.isEnabled = false
                    hold.isEnabled = true
                }
            case .ended: line.finish()
            case .cancelled, .failed: line.cancel()
            default: break
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            line.isEnabled && line.hanger(at: touch.location(in: self)) != nil
        }

        /// The stamp's own tap may keep listening. Scrolling may not once a stamp is in hand.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer)
        }
    }
}

/// A short hold. It goes by the time of the touches themselves, so a moment
/// when the app was busy can't turn a hold into a swipe.
final class StampHold: UIGestureRecognizer {
    private static let duration = 0.22, slack: CGFloat = 7
    /// Where the finger landed, in the window.
    private(set) var start = CGPoint.zero
    private var began: TimeInterval = 0
    private var finger: UITouch?
    private var timer: Timer?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches where touch !== finger {
            guard finger == nil else { ignore(touch, for: event); continue }
            finger = touch
            start = touch.location(in: nil)
            began = touch.timestamp
            timer = .scheduledTimer(timeInterval: Self.duration, target: self, selector: #selector(held), userInfo: nil, repeats: false)
        }
    }

    @objc private func held() { if state == .possible { state = .began } }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        guard state == .possible else { state = .changed; return }
        let point = finger.location(in: nil)
        if finger.timestamp - began >= Self.duration { state = .began }
        else if hypot(point.x - start.x, point.y - start.y) > Self.slack { state = .failed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        timer?.invalidate()
        timer = nil
        finger = nil
    }
}
