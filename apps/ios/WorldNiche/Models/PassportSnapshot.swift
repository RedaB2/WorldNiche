import Foundation

enum PassportDesign: String, CaseIterable, Codable, Sendable {
    case atlas, stamps, poster

    var title: String {
        switch self {
        case .atlas: "Atlas"
        case .stamps: "Stamp book"
        case .poster: "Summit"
        }
    }
}

enum StudioFormat: String, CaseIterable, Codable, Sendable {
    case portrait, square, story

    var ratio: CGFloat {
        switch self {
        case .portrait: 4 / 5
        case .square: 1
        case .story: 9 / 16
        }
    }
    var label: String { rawValue.capitalized }
}

enum StudioPalette: String, CaseIterable, Codable, Sendable {
    case pine, paper, clay, dusk

    var label: String { rawValue.capitalized }

}

/// Public payload, deliberately independent of the owner response and local travel models.
struct PassportSnapshot: Decodable, Sendable, Equatable {
    let countries: [String]
    let design: PassportDesign
    let palette: StudioPalette
    let format: StudioFormat

    var selection: [Country]? {
        guard (1...12).contains(countries.count), countries == Set(countries).sorted() else { return nil }
        let resolved = countries.compactMap { CountryRepository.country(id: $0) }
        guard resolved.map(\.id) == countries else { return nil }
        return resolved
    }
}

enum AppLink {
    case passportEvent, sharedPassport(PassportRoute), invitation

    init?(_ url: URL) {
        if url.absoluteString == "worldniche-event://passport" {
            self = .passportEvent
        } else if let route = PassportRoute(url) {
            self = .sharedPassport(route)
        } else if (url.scheme == "worldniche" && url.host == "invite") ||
                    (url.scheme == "https" && url.pathComponents.dropFirst().first == "invite") {
            // The invitation handler validates the host and token and reports invalid invitations.
            self = .invitation
        } else {
            return nil
        }
    }
}

struct PassportRoute: Identifiable {
    let id = UUID()
    let token: String?

    init?(_ url: URL) {
        guard url.scheme == "https", url.host == "worldniche.app", url.pathComponents.dropFirst().first == "p" else { return nil }
        let value = url.lastPathComponent
        token = Self.valid(value) && url.absoluteString == "https://worldniche.app/p/" + value ? value : nil
    }

    static func valid(_ token: String) -> Bool {
        token.utf8.count == 64 && token.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
