import Foundation

/// The harness has no PhotoKit dependency. Its source generates metadata
/// directly, including coordinates that resolve through the app's bundled map.
@main
struct PhotoCountryScanChecks {
    typealias Sample = PhotoCountryScan.Sample

    private static func date(_ year: Int) -> Date {
        try! Date("\(year)-06-01T12:00:00Z", strategy: .iso8601)
    }

    private static func checkAggregation() throws {
        let path = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson")!
        let map = try PhotoCountryIndex(data: Data(contentsOf: path))
        let paris = map.countryID(latitude: 48.86, longitude: 2.35)
        let lyon = map.countryID(latitude: 45.76, longitude: 4.84)
        let boston = map.countryID(latitude: 42.35, longitude: -71.08)
        precondition(paris == "FR" && lyon == paris && boston == "US")
        let samples: [Sample?] = [
            Sample(country: paris, creationDate: date(2019)), Sample(country: lyon, creationDate: date(2024)),
            Sample(country: lyon, creationDate: date(2024)), Sample(country: paris, creationDate: nil),
            Sample(country: boston, creationDate: date(2023)), Sample(country: "JP", creationDate: nil),
            Sample(country: "MA", creationDate: date(2028)), nil, Sample(country: nil, creationDate: date(2021))
        ]
        let report = try PhotoCountryScan.collect(
            total: samples.count, excluding: ["US"], permission: .limited, now: date(2026),
            access: { .limited }, progress: { _, _ in }, sample: { samples[$0] })
        precondition(report.total == 9 && report.located == 8)
        precondition(report.hints == [
            PhotoCountryHint(id: "FR", count: 4, dates: [2024, 2019].map { DateComponents(year: $0, month: 6, day: 1) }),
            PhotoCountryHint(id: "JP", count: 1, dates: []),
            PhotoCountryHint(id: "MA", count: 1, dates: [])
        ])
        // The return boundary must not grow to include assets, identifiers,
        // timestamps, coordinates, image data or the set of excluded visits.
        precondition(Set(Mirror(reflecting: report).children.compactMap(\.label)) == ["hints", "total", "located"])
        for hint in report.hints {
            precondition(Set(Mirror(reflecting: hint).children.compactMap(\.label)) == ["id", "count", "dates"])
        }
        let empty = try PhotoCountryScan.collect(
            total: 0, excluding: [], permission: .full, access: { .full },
            progress: { current, total in precondition(current == 0 && total == 0) },
            sample: { _ in preconditionFailure("Empty library accessed") })
        precondition(empty.hints.isEmpty && empty.located == 0)
    }

    private static func checkTravelDays() throws {
        let calendar = try PhotoCalendar()
        let newYear = try Date("2022-12-31T15:30:00Z", strategy: .iso8601)
        let second = try Date("2023-01-01T13:25:00Z", strategy: .iso8601)
        let leap = try Date("2024-02-29T09:15:00Z", strategy: .iso8601)
        let ambiguous = try Date("2024-05-12T06:30:00Z", strategy: .iso8601)
        let boundary = try Date("2024-01-01T06:30:00Z", strategy: .iso8601)
        let dst = try Date("2024-07-01T22:30:00Z", strategy: .iso8601)
        precondition(calendar.date(dst, in: "DE") == DateComponents(year: 2024, month: 7, day: 2))
        precondition(calendar.date(ambiguous, in: "US") == DateComponents(year: 2024, month: 5))
        precondition(calendar.date(boundary, in: "US") == nil)
        let samples = [leap, second, newYear, nil, Date(timeIntervalSince1970: .nan), date(2028)]
        for permission in [PhotoCountryAccess.limited, .full] {
            let report = try PhotoCountryScan.collect(
                total: samples.count, excluding: [], permission: permission, now: date(2026),
                access: { permission }, progress: { _, _ in },
                sample: { Sample(country: "JP", creationDate: samples[$0]) })
            let latest = DateComponents(year: 2024, month: 2, day: 29)
            let earlier = DateComponents(year: 2023, month: 1, day: 1)
            precondition(report.hints == [PhotoCountryHint(id: "JP", count: 6, dates: [latest, earlier])])
            precondition(report.hints.first?.suggestedDate == latest)
        }
    }

    private static func checkAccess() throws {
        for denied in [PhotoCountryAccess.undecided, .denied, .restricted] {
            do {
                _ = try PhotoCountryScan.collect(
                    total: 100, excluding: [], permission: denied, access: { denied },
                    progress: { _, _ in preconditionFailure("Started without permission") },
                    sample: { _ in preconditionFailure("Read without permission") })
                preconditionFailure("Unexpected report")
            } catch CocoaError.fileReadNoPermission {}
        }
        var scope = PhotoCountryAccess.full
        var samples = 0
        do {
            _ = try PhotoCountryScan.collect(
                total: 10_000, excluding: [], permission: .full, access: { scope }, progress: { _, _ in }
            ) { _ in
                samples += 1
                if samples == 5 { scope = .limited }
                return Sample(country: "FR", creationDate: nil)
            }
            preconditionFailure("Full-access results leaked into limited access")
        } catch CocoaError.fileReadNoPermission { precondition(samples <= 128) }
        do {
            _ = try PhotoCountryScan.collect(
                total: 3, excluding: [], permission: .limited, access: { scope },
                progress: { done, total in if done == total { scope = .denied } },
                sample: { _ in Sample(country: "FR", creationDate: nil) })
            preconditionFailure("Permission was revoked before delivery")
        } catch CocoaError.fileReadNoPermission {}
    }

    private static func checkCancellation() async throws {
        try await Task.detached {
            var reads = 0
            do {
                _ = try PhotoCountryScan.collect(
                    total: 5_000, excluding: [], permission: .full, access: { .full }, progress: { _, _ in }
                ) { _ in
                    reads += 1
                    if reads == 201 { withUnsafeCurrentTask { $0?.cancel() } }
                    return Sample(country: "MA", creationDate: nil)
                }
                preconditionFailure("Cancelled scan returned results")
            } catch is CancellationError { precondition(reads == 201) }
        }.value
    }

    private static func checkLargeLibrary() throws {
        let size = 500_000
        let sample = Sample(country: "MA", creationDate: date(2020))
        var last = -1, updates = 0
        let result = try PhotoCountryScan.collect(
            total: size, excluding: [], permission: .full, now: date(2026), access: { .full },
            progress: { current, total in
                precondition(total == size && current > last && current <= total)
                last = current
                updates += 1
            },
            sample: { _ in sample })
        precondition(result.total == size && result.located == size && last == size && (2...102).contains(updates))
        precondition(result.hints == [PhotoCountryHint(id: "MA", count: size, dates: [DateComponents(year: 2020, month: 6, day: 1)])])
    }

    static func main() async throws {
        try checkAggregation()
        try checkTravelDays()
        try checkAccess()
        try await checkCancellation()
        try checkLargeLibrary()
        print("PASS: synthetic photo hints, exclusions, privacy, limited and revoked access, cancellation and 500,000 records.")
    }
}
