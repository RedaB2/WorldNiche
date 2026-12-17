#if DEBUG && targetEnvironment(simulator)
import Foundation

/// No system prompt or photo access in automated fixture runs.
@MainActor
final class PhotoImportFixture {
    private let mode: String
    private var removed = false
    private init(mode: String) { self.mode = mode }

    static func make() -> PhotoImportFixture? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-worldniche-photo-hints"),
              args.indices.contains(index + 1) else { return nil }
        return PhotoImportFixture(mode: args[index + 1])
    }

    var access: PhotoCountryAccess {
        switch mode {
        case "limited": .limited
        case "denied": .denied
        case "restricted": .restricted
        default: .full
        }
    }

    func removeFirstCountry() { removed = true }

    func scan(excluding: Set<String>, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> PhotoCountryReport {
        if mode == "slow" {
            progress(200, 70000)
            try await Task.sleep(for: .seconds(30))
        }
        if mode == "changed" { throw CocoaError(.fileReadNoPermission) }
        if mode == "empty" { return .init(hints: [], total: 7, located: 0) }
        // Feed the real aggregation path. Tokyo was already on April 8.
        let paris = try Date("2023-02-26T14:35:00Z", strategy: .iso8601)
        let lyon = try Date("2023-02-23T12:00:00Z", strategy: .iso8601)
        let tokyo = try Date("2025-04-07T15:30:00Z", strategy: .iso8601)
        let samples: [PhotoCountryScan.Sample] = [
            .init(country: "FR", creationDate: paris), .init(country: "FR", creationDate: lyon),
            .init(country: "FR", creationDate: paris), .init(country: "JP", creationDate: tokyo),
            .init(country: "JP", creationDate: tokyo), .init(country: "MA", creationDate: nil)
        ]
        var visible = removed ? Array(samples.dropFirst(3)) : samples
        if mode == "returns" {
            visible = try [
                ("LB", "2024-03-10"), ("US", "2024-02-08"), ("LB", "2024-01-04"),
                ("LB", "2024-03-08"), ("US", "2024-02-14"), ("LB", "2024-01-02")
            ].map { country, day in
                PhotoCountryScan.Sample(country: country, creationDate: try Date(day + "T13:00:00Z", strategy: .iso8601))
            }
        }
        return try PhotoCountryScan.collect(total: visible.count, excluding: excluding, permission: access,
                                            access: { access }, progress: progress, sample: { visible[$0] })
    }
}
#endif
