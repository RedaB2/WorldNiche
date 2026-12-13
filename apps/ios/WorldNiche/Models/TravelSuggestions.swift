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

    // Editorial starting points for exploring each theme. These tags describe ideas to explore.
    // They convey no cost, access or live travel information.
    private var destinations: Set<String> {
        let codes: String
        switch self {
        case .food:
            codes = "AR AM AT BE BR CH CI CN CO ES FR GR HN HU ID IN IT JP JO KR LK MA MX MY PE PT QA SG SN TH TN TR US VN"
        case .music:
            codes = "AM AR AT BJ BO BR BZ CI CO CU CV DE DO ES FI FR GB GH IE IN IT JM JP KR LA LT LV MA MU MX MZ NG NZ PT PY TR TT UG US UY ZA ZM ZW"
        case .history:
            codes = "AL AM AT BA BE BG BJ BO BR BT CA CL CN CO CY CZ DE DK DZ EC EE EG ES ET FR GB GE GH GR GT HN HR HU ID IN IS IT JO JP KE KG KH KR LK MA MT MX NL NO NP OM PE PL PT RO SE SK SM TH TN TR TZ US UZ VA VN ZW"
        case .art:
            codes = "AL AM AR AT AU AZ BA BD BE BO BR BT BW CA CL CN CO CZ DE EC EG ES FI FJ FR GB GH GR GT HR ID IN IE IT JP KR MA MX NG NL PE PL PT RO SE SI SK TH TR US VA VN WS"
        case .nature:
            codes = "AD AR AT AU BA BO BR BT BW BZ CA CH CL CO CR DM EC ES FJ FI GE GR GT HR ID IE IN IS JP KE KG LA LK MG MN MX MY NA NO NP NZ PE PH PW RW SC SE SG SI TH TZ UG US VN WS ZA ZM"
        case .beach:
            codes = "AG AU BB BR BS BZ CO CR CU CV CY DM DO ES FJ FR GD GR HR ID IT JM KE KN LC LK ME MT MU MV MX PA PH PT PW SC SN TH TN TR TZ US VC VN VU WS ZA"
        case .cities:
            codes = "AE AR AT AU BE BR CA CL CN CO CZ DE DK EC EE EG ES FI FR GB GR HU IN IT JP KR LV MA MX MY NL PE PL PT SE SG TH TR US UY VN ZA"
        case .adventure:
            codes = "AD AM AR AT AU BO BT BW BZ CA CH CL CO CR EC FJ GE GT ID IN IS JO KE KG KH LK MA MG MN MY NA NO NP NZ OM PA PE PH PW RW SI TZ UG US VU ZA ZM"
        }
        return Set(codes.split(separator: " ").map(String.init))
    }

    static let byCountry: [String: [TravelStyle]] = {
        var tags: [String: [TravelStyle]] = [:]
        for style in allCases {
            for id in style.destinations { tags[id, default: []].append(style) }
        }
        return tags
    }()
}

/// Absence of a record is an opt-out. Only an explicit save creates a record.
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
    let themes: [TravelStyle]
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

    func costReport(budget: Int?) -> (matches: Bool?, detail: String)? {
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
        let detail = "\(votes) of \(total) recent cost reports were \(label)."
        // A clear majority is required before promoting or demoting a country on cost.
        let matches: Bool? = votes * 3 >= total * 2 ? true : (votes * 3 <= total ? false : nil)
        return (ceiling == nil ? nil : matches, detail)
    }
}

enum TravelSuggestions {
    // Shared OpenAI selections use the public catalog alone. Rotate whole lists
    // between sessions, preserving the model's order within each list.
    private static let discoveryLists: [[String]] = {
        guard let url = Bundle.main.url(forResource: "where-next-discovery", withExtension: "json"),
              let data = try? Data(contentsOf: url), data.count <= 4096,
              let lists = try? JSONDecoder().decode([[String]].self, from: data),
              lists.allSatisfy({ $0.count == 8 }) else { return [] }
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

    // The same country can suit different people with a different outing.
    private static let outings = Dictionary(uniqueKeysWithValues: TravelPersona.all.flatMap { persona in
        persona.outings.map { ($0.key, (choices: Set(persona.answers), outing: $0.value)) }
    })

    /// A country gets one voice even if it has many visits or many matching themes.
    /// Direct choices take precedence over weaker inferences, in declaration order.
    private enum Basis: Comparable {
        case avoided, unknown, visited, highlighted, rated(Int), returned, liked, favorite(Int)
    }

    private struct Example {
        let country: Country
        let styles: Set<TravelStyle>
        let basis: Basis
        let detail: String
    }

    private static func examples(groups: [String: [TravelVisit]], order: [String],
                                 feedback: [String: Bool]) -> [Example] {
        let ranked = order.filter { groups[$0] != nil }
        let favorites = ranked.prefix(min(3, (ranked.count + 1) / 2))
        func highlights(_ id: String) -> Set<TravelStyle> {
            Set(groups[id, default: []].flatMap(\.styles).compactMap(TravelStyle.init(rawValue:)))
        }
        func themes(_ id: String) -> Set<TravelStyle> {
            let chosen = highlights(id)
            return chosen.isEmpty ? Set(TravelStyle.byCountry[id, default: []]) : chosen
        }
        return Set(groups.keys).union(feedback.keys).sorted().compactMap { id in
            guard let country = CountryRepository.country(id: id), country.id == id else { return nil }
            guard let visits = groups[id] else {
                return Example(country: country, styles: themes(id), basis: feedback[id] == true ? .liked : .avoided,
                               detail: "your pick of \(country.name)")
            }
            if let rank = favorites.firstIndex(of: id) {
                // Look for what distinguished this favorite from the next one.
                // A lower rank alone never counts as a dislike.
                let all = themes(id)
                let next = ranked.dropFirst(rank + 1).first
                let distinct = all.subtracting(next.map(themes) ?? [])
                return Example(country: country, styles: distinct.isEmpty ? all : distinct, basis: .favorite(-rank),
                               detail: "\(country.name), your No. \(rank + 1) country")
            }
            let styles = highlights(id)
            let ratings = visits.compactMap(\.rating)
            if visits.count > 1, ratings.allSatisfy({ $0 > 3 }) {
                let rated = ratings.max().map { "your \($0)-star visit to \(country.name)" }
                return Example(country: country, styles: styles, basis: .returned,
                               detail: rated ?? "your return trips to \(country.name)")
            }
            if !ratings.isEmpty {
                let mean = Double(ratings.reduce(0, +)) / Double(ratings.count)
                let stars = Int(mean.rounded())
                let detail = visits.count == 1 ? "your \(stars)-star visit to \(country.name)" : "your visits to \(country.name)"
                return Example(country: country, styles: styles, basis: stars < 3 ? .avoided : .rated(stars), detail: detail)
            }
            return Example(country: country, styles: styles, basis: styles.isEmpty ? .visited : .highlighted,
                           detail: "your visit to \(country.name)")
        }
    }

    private struct Candidate {
        let place: PlaceSuggestion
        let model: Int
        let budgetMatch: Bool?
        let fit: Int
        let interests: Int
        let example: Basis
        let support: Int
        let rating: Double
        let tie: UInt64

        // The model orders its own shortlist. Offline, compare the actual
        // tradeoffs first. One strong signal can beat many broad theme matches.
        static func preferred(_ a: Self, _ b: Self) -> Bool {
            if a.model != b.model { return a.model < b.model }
            if (a.budgetMatch == false) != (b.budgetMatch == false) { return b.budgetMatch == false }
            if a.fit != b.fit { return a.fit > b.fit }
            if a.budgetMatch != b.budgetMatch { return a.budgetMatch == true }
            if a.interests != b.interests { return a.interests > b.interests }
            if a.example != b.example { return a.example > b.example }
            if a.support != b.support { return a.support > b.support }
            if a.rating != b.rating { return a.rating > b.rating }
            return a.tie < b.tie
        }
    }

    static func ranked(preferences: SuggestionPreferences?,
                       visits: @autoclosure () -> [TravelVisit],
                       personalOrder: @autoclosure () -> [String] = [],
                       evidence: [String: ReviewSignal] = [:],
                       modelIDs: [String] = [],
                       useDiscovery: Bool = false,
                       seed: Int) -> [PlaceSuggestion] {
        var groups: [String: [TravelVisit]] = [:]
        var history: [Example] = []
        let answers = Set(preferences?.persona?.answers ?? [])
        let picks: [String]
        if let preferences {
            groups = Dictionary(grouping: visits(), by: \.countryId)
            history = examples(groups: groups, order: personalOrder(), feedback: preferences.feedback)
            // Stay on general picks while personalized results are pending, offline
            // or exhausted. A device-only choice retains local ranking.
            picks = modelIDs + (useDiscovery ? discoveryIDs(seed: seed) : [])
        } else {
            // Never use a cached personal list after a withdrawal or account change.
            picks = discoveryIDs(seed: seed)
        }
        var modelOrder: [String: Int] = [:]
        for (position, id) in picks.enumerated() where modelOrder[id] == nil {
            modelOrder[id] = position
        }

        let cold = answers.isEmpty && history.isEmpty && preferences?.interests.isEmpty != false && preferences?.budget == nil
        var ranked: [Candidate] = []
        for country in CountryRepository.countries {
            let id = country.id
            guard groups[id] == nil, preferences?.feedback[id] != false else { continue }
            let tags = TravelStyle.byCountry[id, default: []]
            let chosen = tags.filter { preferences?.interests.contains($0) == true }
            var support = 0
            var closest = Basis.unknown
            var inspiration: String?
            for example in history where example.country.id != id {
                let shared = tags.first(where: example.styles.contains)
                guard shared != nil || example.country.region == country.region else { continue }
                support += example.basis == .avoided ? -1 : 1
                guard example.basis > closest else { continue }
                closest = example.basis
                inspiration = example.detail
            }
            let reviews = preferences == nil ? nil : evidence[id]
            let cost = reviews?.costReport(budget: preferences?.budget)
            let idea = outings[id]
            let fit = idea?.choices.intersection(answers).count ?? 0
            let tie = order(id, seed: seed)
            let text: String
            if let idea, fit == answers.count, !answers.isEmpty || (inspiration == nil && chosen.isEmpty) {
                text = idea.outing.invitation
            } else if let topic = TravelTopic.byCountry[id] {
                text = topic.invitation(answers: answers, interests: chosen, inspiration: inspiration, variation: tie)
            } else {
                text = "Start with a look at \(country.capital) in \(country.region)."
            }
            let suggestion = PlaceSuggestion(country: country, themes: chosen.isEmpty ? tags : chosen,
                                             reason: text, cost: cost?.detail)
            // After exhausting close matches, open up the entire catalog.
            let priority = cold && idea != nil ? 1 : (fit >= answers.count - 1 ? fit : 0)
            let rating = reviews.flatMap { $0.hasRatings ? $0.rating : nil } ?? 0
            ranked.append(Candidate(place: suggestion, model: modelOrder[id] ?? Int.max, budgetMatch: cost?.matches,
                                    fit: priority, interests: chosen.count, example: closest, support: support,
                                    rating: rating, tie: tie))
        }
        return ranked.sorted(by: Candidate.preferred).map(\.place)
    }

    // Mix the seed and country code to vary equal matches between sessions.
    private static func order(_ id: String, seed: Int) -> UInt64 {
        var value = id.utf8.reduce(UInt64(truncatingIfNeeded: seed)) { ($0 &* 257) &+ UInt64($1) }
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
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
