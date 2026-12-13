import Foundation

enum TravelStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case food = "Food", music = "Music", history = "History", art = "Art"
    case nature = "Nature", beach = "Beach", cities = "Cities", adventure = "Adventure"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .music: "music.note"
        case .history: "building.columns"
        case .art: "paintpalette"
        case .nature: "leaf"
        case .beach: "beach.umbrella"
        case .cities: "building.2"
        case .adventure: "mountain.2"
        }
    }
}

/// A saved style can predate permission. The account grant controls access.
struct SuggestionPreferences: Codable, Equatable, Sendable {
    var interests = Set<TravelStyle>()
    var budget: Int?
    var feedback: [String: Bool] = [:]
    var answers: [TravelChoice]?

    var persona: TravelPersona? {
        guard let answers else { return nil }
        return TravelPersona.all.first { $0.answers == answers }
    }

    static func read(_ data: Data?) -> Self? {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data),
              (1...3).contains(value.budget ?? 1),
              value.answers == nil || value.persona != nil else { return nil }
        return value
    }
}

struct PlaceSuggestion: Identifiable, Equatable, Sendable {
    let country: Country
    let reason: String
    let cost: String?
    var id: String { country.id }
}

/// Keep only draw history. Re-filter the current ranking on every spin so a pass,
/// a newly logged visit or a fresher shortlist takes effect immediately.
struct DiscoveryDeck: Sendable {
    private var drawn = Set<String>()
    private var last: String?

    mutating func draw(from ranked: [PlaceSuggestion], excluding focused: String? = nil) -> PlaceSuggestion? {
        guard !ranked.isEmpty else { return nil }
        let fresh = ranked.filter { $0.id != last && $0.id != focused }
        let choices = fresh.isEmpty ? ranked.filter { $0.id != last } : fresh
        let next = choices.first { !drawn.contains($0.id) }
        if next == nil { drawn.removeAll() }
        let pick = next ?? choices.first ?? ranked[0]
        drawn.insert(pick.id)
        last = pick.id
        return pick
    }
}

/// Country-wide aggregate of recent visible reviews.
/// Never infer a country's affordability from the cost of a trip elsewhere.
extension ReviewSignal {
    var hasRatings: Bool { count >= 3 && (1...5).contains(rating) }

    func costReport(budget: Int?) -> String? {
        guard hasRatings, [affordable, moderate, pricey].allSatisfy({ (0...count).contains($0) }),
              count <= Int.max / 10 else { return nil }
        let total = affordable + moderate + pricey
        guard (3...count).contains(total) else { return nil }
        let costs = [affordable, moderate, pricey]
        let ceiling = budget == 3 ? nil : budget
        let level = ceiling ?? (affordable >= max(moderate, pricey) ? 1 : (moderate >= pricey ? 2 : 3))
        guard (1...3).contains(level) else { return nil }
        let votes = ceiling == nil ? costs[level - 1] : costs.prefix(level).reduce(0, +)
        let label = String(repeating: "$", count: level) + (ceiling != nil && level > 1 ? " or less" : "")
        return "\(votes) of \(total) recent cost reports were \(label)."
    }
}

enum TravelSuggestions {
    // Shared OpenAI selections use the public catalog alone. Rotate whole lists
    // between sessions, preserving the model's order within each list.
    private static let discoveryLists: [[String]] = {
        guard let url = Bundle.main.url(forResource: "where-next-discovery", withExtension: "json"),
              let data = try? Data(contentsOf: url), data.count <= 4096,
              let lists = try? JSONDecoder().decode([[String]].self, from: data),
              lists.count == 6, lists.allSatisfy({ $0.count == 8 }) else { return [] }
        let ids = lists.flatMap { $0 }
        guard Set(ids).count == ids.count, Set(ids).isSubset(of: CountryRepository.countries.map(\.id))
        else { return [] }
        return lists
    }()

    static func discoveryIDs(seed: Int) -> [String] {
        guard !discoveryLists.isEmpty else { return [] }
        let start = Int(seed.magnitude % UInt(discoveryLists.count))
        return (discoveryLists[start...] + discoveryLists[..<start]).flatMap { $0 }
    }

    /// Keep the model order intact. The client only checks eligibility and supplies
    /// catalog text. No consent means no personal list or visit log access.
    static func picks(preferences: SuggestionPreferences?,
                      visits: @autoclosure () -> [TravelVisit],
                      evidence: [String: ReviewSignal] = [:],
                      modelIDs: [String] = [],
                      seed: Int) -> [PlaceSuggestion] {
        let personal = preferences == nil ? [] : modelIDs
        var seen = Set<String>()
        if let preferences {
            seen.formUnion(visits().map(\.countryId))
            seen.formUnion(preferences.feedback.filter { !$0.value }.keys)
        }
        return (personal + discoveryIDs(seed: seed)).compactMap { id in
            guard seen.insert(id).inserted, let country = CountryRepository.country(id: id),
                  country.id == id, let topic = TravelTopic.byCountry[id] else { return nil }
            let style = personal.contains(id) ? preferences : nil
            let text = style?.persona?.outings[id]?.invitation ?? topic.invitation(
                answers: Set(style?.answers ?? []), interests: style?.interests ?? [], variation: seed)
            let cost = style?.budget.flatMap { evidence[id]?.costReport(budget: $0) }
            return PlaceSuggestion(country: country, reason: text, cost: cost)
        }
    }
}

/// Only topical preferences and already-public catalog text enter the device model.
/// A response can select an existing source. Generated text is never displayed.
struct SuggestedStory: Identifiable, Sendable {
    let country: Country
    let fact: HistoricalFact
    var id: String { fact.id }

    static func prompt(for interests: Set<TravelStyle>, options: [Self]) -> String {
        let themes = interests.map(\.rawValue).sorted().joined(separator: ", ")
        let menu = options.enumerated().map { index, option in
            "\(index + 1)) \(option.country.name). \(option.fact.title). \(option.fact.body.prefix(360))"
        }
        return """
        Pick the story most relevant to \(themes). If several match, choose one that could spark a conversation.
        Begin catalog
        \(menu.joined(separator: "\n"))
        End catalog
        """
    }

    static func selection(_ answer: String?, options: [Self]) -> Self? {
        guard let answer, let index = Int(answer.trimmingCharacters(in: .whitespacesAndNewlines)),
              index > 0, index <= options.count else { return nil }
        return options[index - 1]
    }
}
