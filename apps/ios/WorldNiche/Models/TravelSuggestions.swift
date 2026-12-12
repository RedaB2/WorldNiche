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

    static func read(_ data: Data?) -> Self? {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data),
              (1...3).contains(value.budget ?? 1) else { return nil }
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

/// The only network input is a country-wide aggregate of recent visible reviews.
/// Never infer a country's affordability from the cost of a trip elsewhere.
extension ReviewSignal {
    var hasRatings: Bool { count >= 3 && (1...5).contains(rating) }

    func costReport(budget: Int?) -> (score: Int, detail: String)? {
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
        let score = votes * 3 >= total * 2 ? 24 : (votes * 3 <= total ? -24 : 0)
        return (ceiling == nil ? 0 : score, detail)
    }
}

enum TravelSuggestions {
    private struct Affinity {
        var score = 0
        var example: String?

        mutating func learn(_ weight: Int, example: String) {
            score += weight
            if weight > 0 && self.example == nil { self.example = example }
        }

        var weight: Int { min(6, max(-6, score)) }
    }

    static func ranked(preferences: SuggestionPreferences?,
                       visits: @autoclosure () -> [TravelVisit],
                       personalOrder: @autoclosure () -> [String] = [],
                       evidence: [String: ReviewSignal] = [:],
                       seed: Int) -> [PlaceSuggestion] {
        var visited = Set<String>()
        var styleAffinity: [TravelStyle: Affinity] = [:]
        var regionAffinity: [String: Affinity] = [:]
        let countries = CountryRepository.countries
        let byID = Dictionary(uniqueKeysWithValues: countries.map { ($0.id, $0) })

        if let preferences {
            for visit in visits() {
                guard let country = byID[visit.countryId] else { continue }
                visited.insert(country.id)
                let weight = visit.rating.map { $0 - 3 } ?? 0
                let source = visit.rating.map { "your \($0)-star visit to \(country.name)" } ?? "your visit to \(country.name)"
                if weight != 0 {
                    regionAffinity[country.region, default: Affinity()].learn(weight, example: source)
                }
                for style in visit.styles.compactMap(TravelStyle.init(rawValue:)) {
                    styleAffinity[style, default: Affinity()].learn(visit.rating == nil ? 1 : weight * 2, example: source)
                }
            }
            // Only a deliberately ranked favorite earns this boost. Unranked
            // countries are neutral, even when the person has many visits.
            for (position, id) in personalOrder().prefix(3).enumerated() {
                guard visited.contains(id), let country = byID[id] else { continue }
                let weight = 3 - position
                let source = "\(country.name), your No. \(position + 1) country"
                regionAffinity[country.region, default: Affinity()].learn(weight, example: source)
                for style in TravelStyle.byCountry[id, default: []] {
                    styleAffinity[style, default: Affinity()].learn(weight, example: source)
                }
            }
            for id in preferences.feedback.keys.sorted() {
                guard let country = byID[id] else { continue }
                let weight = preferences.feedback[id] == true ? 2 : -2
                let source = "your pick of \(country.name)"
                regionAffinity[country.region, default: Affinity()].learn(weight, example: source)
                for style in TravelStyle.byCountry[id, default: []] {
                    styleAffinity[style, default: Affinity()].learn(weight, example: source)
                }
            }
        }

        var ranked: [(place: PlaceSuggestion, score: Int, tie: UInt64)] = []
        for country in countries {
            let id = country.id
            guard !visited.contains(id), preferences?.feedback[id] != false else { continue }
            let tags = TravelStyle.byCountry[id, default: []]
            var matches: [TravelStyle] = []
            var score = tags.isEmpty ? -1 : 0
            var reason: String?
            for tag in tags {
                let chosen = preferences?.interests.contains(tag) == true
                let learned = styleAffinity[tag]
                if chosen { score += 8 }
                score += learned?.weight ?? 0
                if chosen || (learned?.weight ?? 0) > 0 { matches.append(tag) }
                if reason == nil, let learned, learned.weight > 0, let name = learned.example {
                    reason = "\(tag.rawValue) picks inspired by \(name)."
                }
            }
            if let region = regionAffinity[country.region] {
                score += region.weight
                if reason == nil, region.weight > 0, let name = region.example {
                    reason = "More of \(country.region), like \(name)."
                }
            }
            if preferences?.feedback[id] == true {
                score += 1
                reason = "You liked this idea."
            }
            let reviews = preferences == nil ? nil : evidence[id]
            let cost = reviews?.costReport(budget: preferences?.budget)
            score += cost?.score ?? 0
            if let reviews, reviews.hasRatings {
                score += Int((reviews.rating - 3).rounded())
                if reason == nil && reviews.rating >= 4 {
                    reason = "\(reviews.rating.formatted(.number.precision(.fractionLength(1)))) stars from \(reviews.count) recent reviews."
                }
            }

            let themes = matches.isEmpty ? tags : matches
            let text = reason ?? (matches.isEmpty ? country.region : "Matches your interests.")
            let suggestion = PlaceSuggestion(country: country, themes: themes, reason: text, cost: cost?.detail)
            ranked.append((suggestion, score, order(id, seed: seed)))
        }
        ranked.sort { $0.score != $1.score ? $0.score > $1.score : $0.tie < $1.tie }
        return ranked.map(\.place)
    }

    // Mix the edition and ISO code so ties rotate each day and remain stable while scrolling.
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
