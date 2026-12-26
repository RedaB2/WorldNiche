#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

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

    /// Synthetic scenery. Automated runs never open the photo library.
    static func picture(_ index: Int) -> CGImage? {
        let size = CGSize(width: 400, height: 320), hue = CGFloat((index * 37) % 100) / 100
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hue: hue, saturation: 0.25, brightness: 0.95, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: 0.12, saturation: 0.4, brightness: 1, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 250, y: 50, width: 70, height: 70))
            for layer in 0..<3 {
                UIColor(hue: hue + 0.05 * CGFloat(layer), saturation: 0.4, brightness: 0.7 - 0.17 * CGFloat(layer), alpha: 1).setFill()
                let y = 170 + CGFloat(layer) * 48
                context.cgContext.fillEllipse(in: CGRect(x: -120 + CGFloat(layer) * 130, y: y, width: 460, height: 300))
            }
        }.cgImage
    }

    var access: PhotoCountryAccess {
        switch mode {
        case "limited", "limited-empty": .limited
        case "denied": .denied
        case "restricted": .restricted
        default: .full
        }
    }

    func removeFirstCountry() { removed = true }

    private var expanded = false
    func manageSelection() { expanded = true }

    func scan(excluding: Set<String>, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> PhotoCountryReport {
        if mode == "slow" {
            progress(200, 70000)
            try await Task.sleep(for: .seconds(30))
        }
        if mode == "changed" { throw CocoaError(.fileReadNoPermission) }
        if mode == "empty" || (mode == "limited-empty" && !expanded) { return .init(hints: [], total: 7, located: 0) }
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
        if mode == "world" || mode == "crowded" {
            let stops = mode == "world"
                ? [("MX", "2023-01-14"), ("FR", "2023-04-09"), ("IS", "2024-09-03"), ("NZ", "2024-11-21"), ("US", "2025-03-06"),
                   ("BR", "2025-06-18"), ("FR", "2025-11-02"), ("MA", "2026-02-10"), ("JP", "2026-05-04")]
                : (0..<400).map { index in
                    (CountryRepository.countries[(index * 37) % 195].id,
                     "\(1990 + index / 12)-\(String(format: "%02d", 1 + index % 12))-05")
                }
            visible = try stops.map { PhotoCountryScan.Sample(country: $0.0, creationDate: try Date($0.1 + "T12:00:00Z", strategy: .iso8601)) }
        }
        return try PhotoCountryScan.collect(total: visible.count, excluding: excluding, permission: access,
                                            access: { access }, progress: progress, sample: { visible[$0] })
    }
}
#endif
