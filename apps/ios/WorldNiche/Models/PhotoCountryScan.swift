import Foundation

nonisolated enum PhotoCountryAccess: Sendable, Equatable {
    case undecided, limited, full, denied, restricted

    func requireReadable() throws {
        guard self == .limited || self == .full else { throw CocoaError(.fileReadNoPermission) }
    }
}

nonisolated struct PhotoCountryHint: Identifiable, Sendable, Equatable {
    enum Evidence: Sendable {
        case single, abroad, gap
    }

    let country: String
    let count: Int
    let dates: [DateComponents]
    var index = 0
    var evidence = Evidence.single

    // Stable within this review, independent of any PhotoKit identifier.
    var id: String { index == 0 ? country : "\(country)_\(index)" }

    var suggestedDate: DateComponents? {
        dates.first { $0.day != nil } ?? dates.first
    }
}

/// Days with photos in one stay, in UTC and counted from 1970. A local date can
/// be unknown for evening photos, but the number of days never is.
nonisolated struct PhotoStay: Sendable {
    let days: Int
    let first: Int
    let last: Int
}

nonisolated struct PhotoCountryReport: Sendable {
    let hints: [PhotoCountryHint]
    let total: Int
    let located: Int
    /// By the identifier of each hint. A hint without dates has none.
    var stays: [String: PhotoStay] = [:]
}

/// Consume one asset at a time. A nil sample has no valid geotag. A sample
/// with no country has a geotag outside the supported country shapes.
nonisolated enum PhotoCountryScan {
    struct Sample {
        let country: String?
        let creationDate: Date?
    }

    fileprivate struct Observations {
        var count = 0
        var dates = Set<DateComponents>()
        var days = [Int]()
        var evidence = PhotoCountryHint.Evidence.single
    }

    fileprivate struct Tally {
        var count = 0
        var days = [Int: Observations]()
    }

    /// Between two consecutive days in the same country, every other
    /// observed day is necessarily abroad. Use UTC only for the ordering
    /// and gaps. A burst counts once, irrespective of the photo count.
    struct Timeline {
        let gap: Int
        let days: [Int]
        let positions: [Int: Int]

        init(_ observed: Set<Int>, gap: Int) {
            self.gap = gap
            days = observed.sorted()
            positions = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($1, $0) })
        }

        func separation(from start: Int, to end: Int) -> PhotoCountryHint.Evidence? {
            guard end - start >= 4, let left = positions[start], let right = positions[end] else { return nil }
            let away = days[(left + 1)..<right]
            // A sustained absence, or a sparse sample well inside a week
            // away. Ignore quick border crossings and same-day connections.
            if let first = away.first, let last = away.last, last - first >= 2 {
                return .abroad
            }
            if end - start >= 7, away.contains(where: { $0 - start >= 2 && end - $0 >= 2 }) {
                return .abroad
            }
            // A gap alone is weak evidence. Flag both sides for review.
            return end - start >= gap ? .gap : nil
        }

        fileprivate func hints(for country: String, tally: Tally) throws -> [(PhotoCountryHint, PhotoStay?)] {
            var groups = [Observations]()
            var current = Observations()
            var previous: Int?
            for day in tally.days.keys.sorted() {
                try Task.checkCancellation()
                if let previous, let reason = separation(from: previous, to: day) {
                    if current.evidence != .gap { current.evidence = reason }
                    groups.append(current)
                    current = Observations(evidence: reason)
                }
                let observations = tally.days[day]!
                current.count += observations.count
                current.dates.formUnion(observations.dates)
                current.days.append(day)
                previous = day
            }
            groups.append(current)
            return groups.reversed().enumerated().map { index, group in
                let dates = group.dates.sorted {
                    ($0.year ?? 0, $0.month ?? 0, $0.day ?? 0) > ($1.year ?? 0, $1.month ?? 0, $1.day ?? 0)
                }
                // Photos without a usable date never start or split a trip.
                let count = groups.count == 1 ? tally.count : group.count
                let stay = group.days.first.map { PhotoStay(days: group.days.count, first: $0, last: group.days.last ?? $0) }
                return (PhotoCountryHint(country: country, count: count, dates: dates,
                                         index: index, evidence: group.evidence), stay)
            }
        }
    }

    static func collect(
        total: Int, excluding: Set<String>, permission: PhotoCountryAccess, now: Date = .now, gap: Int = 30,
        access: () -> PhotoCountryAccess, progress: (Int, Int) -> Void,
        sample: (Int) -> Sample?
    ) throws -> PhotoCountryReport {
        func validate() throws {
            try Task.checkCancellation()
            try permission.requireReadable()
            guard access() == permission else { throw CocoaError(.fileReadNoPermission) }
        }
        try validate()
        let calendar = try PhotoCalendar()
        var tallies: [String: Tally] = [:]
        var observed = Set<Int>()
        var located = 0
        var processed = 0
        var lastProgress = 0
        let progressInterval = max(1, total / 100)
        progress(0, total)
        while processed < total {
            try validate()
            // Drain PhotoKit and Foundation objects independently of library size.
            let end = processed + min(128, total - processed)
            try autoreleasepool {
                for index in processed..<end {
                    try Task.checkCancellation()
                    guard let photo = sample(index) else { continue }
                    located += 1
                    guard let country = photo.country else { continue }
                    tallies[country, default: Tally()].count += 1
                    guard let date = photo.creationDate, date.timeIntervalSinceReferenceDate.isFinite,
                          date <= now else { continue }
                    if let day = calendar.date(date, in: country) {
                        let bucket = Int(floor(date.timeIntervalSince1970 / 86400))
                        observed.insert(bucket)
                        tallies[country, default: Tally()].days[bucket, default: Observations()].count += 1
                        tallies[country, default: Tally()].days[bucket, default: Observations()].dates.insert(day)
                    }
                }
            }
            processed = end
            if processed == total || processed - lastProgress >= progressInterval {
                try validate()
                progress(processed, total)
                lastProgress = processed
            }
        }
        // Logged and excluded countries still provide evidence of travel.
        let timeline = Timeline(observed, gap: gap)
        let ordered = tallies.filter { !excluding.contains($0.key) }.sorted {
            $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
        }
        var hints = [PhotoCountryHint](), stays = [String: PhotoStay]()
        for (country, tally) in ordered {
            try validate()
            for (hint, stay) in try timeline.hints(for: country, tally: tally) {
                hints.append(hint)
                stays[hint.id] = stay
            }
        }
        try validate()
        return PhotoCountryReport(hints: hints, total: total, located: located, stays: stays)
    }
}
