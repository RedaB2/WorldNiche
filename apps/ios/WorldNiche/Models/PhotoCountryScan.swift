import Foundation

nonisolated enum PhotoCountryAccess: Sendable, Equatable {
    case undecided, limited, full, denied, restricted

    func requireReadable() throws {
        guard self == .limited || self == .full else { throw CocoaError(.fileReadNoPermission) }
    }
}

nonisolated struct PhotoCountryHint: Identifiable, Sendable, Equatable {
    let id: String
    let count: Int
    // Unique calendar dates, never timestamps. One suggestion per country
    // avoids treating a span between trips as a single stay.
    let dates: [DateComponents]

    var suggestedDate: DateComponents? {
        dates.first { $0.day != nil } ?? dates.first
    }
}

nonisolated struct PhotoCountryReport: Sendable {
    let hints: [PhotoCountryHint]
    let total: Int
    let located: Int
}

/// Consume one asset at a time. A nil sample has no valid geotag. A sample
/// with no country has a geotag outside the supported country shapes.
nonisolated enum PhotoCountryScan {
    struct Sample {
        let country: String?
        let creationDate: Date?
    }

    private struct Tally {
        var count = 0
        var dates = Set<DateComponents>()
    }

    static func collect(
        total: Int, excluding: Set<String>, permission: PhotoCountryAccess, now: Date = .now,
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
                    guard let country = photo.country, !excluding.contains(country) else { continue }
                    tallies[country, default: Tally()].count += 1
                    guard let date = photo.creationDate, date.timeIntervalSinceReferenceDate.isFinite,
                          date <= now else { continue }
                    if let day = calendar.date(date, in: country) {
                        tallies[country, default: Tally()].dates.insert(day)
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
        var hints: [PhotoCountryHint] = tallies.map { id, value in
            let dates = value.dates.sorted {
                ($0.year ?? 0, $0.month ?? 0, $0.day ?? 0) > ($1.year ?? 0, $1.month ?? 0, $1.day ?? 0)
            }
            return PhotoCountryHint(id: id, count: value.count, dates: dates)
        }
        hints.sort { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
        try validate()
        return PhotoCountryReport(hints: hints, total: total, located: located)
    }
}
