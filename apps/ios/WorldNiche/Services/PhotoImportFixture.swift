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
        let hints: [PhotoCountryHint] = [
            .init(id: "FR", count: 13, years: [2024, 2023]),
            .init(id: "JP", count: 8, years: [2025]),
            .init(id: "MA", count: 2, years: [])
        ]
        let visible = removed ? Array(hints.dropFirst()) : hints
        let count = visible.map(\.count).reduce(0, +)
        return .init(hints: visible.filter { !excluding.contains($0.id) }, total: count, located: count)
    }
}
#endif
