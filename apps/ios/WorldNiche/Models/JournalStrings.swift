import CoreGraphics
import Foundation

/// Where every stamp hangs, worked out from counts alone. Nothing here reads a
/// view, so a drag can ask for a new place without any layout pass.
struct JournalStrings: Equatable {
    /// The room one string has. `usable` leaves out a column the system keeps.
    struct Space: Equatable {
        var width: CGFloat
        var usable: CGFloat
        var stamp: CGFloat = 88
        var hung: CGFloat = 170
        /// Reads from the right.
        var mirrored = false

        /// About four on a phone. Wider screens use the width they have.
        var perString: Int {
            let run = usable - 30
            return max(1, usable < 500 ? min(4, Int(run / (stamp * 0.96))) : Int(run / 112))
        }

        func spacing(_ count: Int) -> CGFloat { min(118, (usable - 30) / CGFloat(max(1, count))) }
        func center(_ slot: Int, of count: Int, spacing: CGFloat) -> CGFloat {
            let offset = (CGFloat(slot) - CGFloat(count - 1) / 2) * spacing
            return usable / 2 + (mirrored ? -offset : offset)
        }

        /// How far the string dips at this point.
        func sag(_ x: CGFloat) -> CGFloat { 16 * sin(.pi * min(1, max(0, (x + 8) / (width + 16)))) + 2 }
    }

    /// A level from 5 to 1, or 0 for countries without stars, and a position in it.
    struct Place: Equatable { var level: Int, index: Int }

    struct Row: Equatable, Identifiable {
        let level: Int
        let line: Int
        let y: CGFloat
        let height: CGFloat
        var id: Int { level * 100 + line }
        var isLoose: Bool { level == 0 }
        /// The string itself starts a little below the level's stars.
        var string: CGFloat { y + 26 }
    }

    struct Slot: Equatable {
        let row: Int
        let x: CGFloat
        /// The peg, or the top of a loose stamp.
        let y: CGFloat
        let angle: Double
    }

    let space: Space
    let rows: [Row]
    let slots: [String: Slot]
    let height: CGFloat
    private let others: [[String]]

    /// `levels[0]` holds countries without stars. While a stamp is lifted every
    /// level shows with room for it. Rows then keep their place as it moves.
    init(levels: [[String]], space: Space, lifted: String? = nil, over place: Place? = nil) {
        let per = space.perString
        let others = levels.map { ids in lifted == nil ? ids : ids.filter { $0 != lifted } }
        var rows: [Row] = [], slots: [String: Slot] = [:], y: CGFloat = 0
        for level in others.indices.reversed() {
            let ids = others[level]
            let lines = lifted == nil ? (ids.count + per - 1) / per : ids.count / per + 1
            var hung: [String?] = ids
            if let place, place.level == level { hung.insert(nil, at: min(max(0, place.index), ids.count)) }
            for line in 0..<lines {
                // Without a stamp to hang, an empty level needs only its string.
                // The lifted stamp's own level keeps its height, so the point it
                // was lifted from still belongs to that level.
                // A level's last string leaves some air above the next level's stars.
                let height = levels[level].isEmpty ? (level == 0 ? 120 : 58) : space.hung + (line == lines - 1 ? 8 : 0)
                let row = Row(level: level, line: line, y: y, height: height)
                let shown = hung.dropFirst(line * per).prefix(per)
                let spacing = space.spacing(lines > 1 && hung.count > per ? per : shown.count)
                for (offset, id) in shown.enumerated() {
                    guard let id else { continue }
                    let x = space.center(offset, of: shown.count, spacing: spacing)
                    let lean = CGFloat(offset) - CGFloat(shown.count - 1) / 2
                    slots[id] = Slot(row: rows.count, x: x, y: level == 0 ? y + 22 : row.string + space.sag(x),
                                     angle: level == 0 ? -7 : Double(lean) * -1.2)
                }
                rows.append(row)
                y += height
            }
        }
        self.space = space
        self.rows = rows
        self.slots = slots
        self.others = others
        height = y
    }

    /// The place under a stamp held at this point. It depends only on where the
    /// other stamps are, so making room for the stamp can't move its own target.
    func place(at point: CGPoint) -> Place? {
        guard let row = rows.first(where: { point.y + 40 < $0.y + $0.height }) ?? rows.last else { return nil }
        let per = space.perString, start = row.line * per
        let count = min(per, max(0, others[row.level].count - start) + 1)
        let wrapped = others[row.level].count + 1 > per
        let spacing = space.spacing(wrapped ? per : count)
        let first = space.center(0, of: count, spacing: spacing)
        let slot = Int(((space.mirrored ? first - point.x : point.x - first) / spacing).rounded())
        return Place(level: row.level, index: start + min(count - 1, max(0, slot)))
    }
}
