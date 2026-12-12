import Foundation

@main struct SuggestionChecks {
    static func main() throws {
        var count = 0
        func check(_ test: Bool, _ description: String) {
            precondition(test, description)
            count += 1
        }
        let ids = Set(CountryRepository.countries.map(\.id))
        check(Set(TravelStyle.byCountry.keys).isSubset(of: ids), "Every tag must target a catalog country")
        var opened = false
        let visit = TravelVisit(countryId: "FR", rating: 5, styles: ["Music"], memory: "SECRET", city: "PRIVATE")
        func read() -> [TravelVisit] { opened = true; return [visit] }
        let low = ReviewSignal(count: 8, rating: 4, affordable: 5, moderate: 2, pricey: 0)
        let high = ReviewSignal(count: 8, rating: 4, affordable: 0, moderate: 1, pricey: 7)
        let cold = TravelSuggestions.ranked(preferences: nil, visits: read(), evidence: ["FR": low], seed: 1)
        check(!opened && Set(cold.map(\.id)) == ids, "Cold start never reads the visit log")
        check(cold == TravelSuggestions.ranked(preferences: nil, visits: [], seed: 1), "Default ranking ignores review evidence")
        check(cold != TravelSuggestions.ranked(preferences: nil, visits: [], seed: 2), "Daily picks rotate")
        var settings = SuggestionPreferences(interests: [.food], budget: 1)
        check(SuggestionPreferences.read(try JSONEncoder().encode(settings)) == settings, "Preferences round-trip")
        check(SuggestionPreferences.read(Data()) == nil, "Invalid settings never opt in")
        let picks = TravelSuggestions.ranked(preferences: settings, visits: [visit, visit], evidence: ["CL": low, "IT": high], seed: 1)
        check(Set(picks.map(\.id)) == ids.subtracting(["FR"]) && picks.count == 194, "Repeat visits do not duplicate or suggest visited countries")
        check(picks.first?.id == "CL" && picks.first?.cost?.contains("5 of 7") == true, "Budget favors corroborated reports with honest counts")
        check(picks.last?.id == "IT", "Cost mismatches demote similar destinations")
        check(ReviewSignal(count: 10, rating: 5, affordable: 2, moderate: 0, pricey: 0).costReport(budget: 1) == nil, "Sparse cost evidence is excluded")
        check(picks.contains { $0.reason.contains("5-star visit to France") }, "Explain rating impact")
        check(!String(describing: picks).contains("SECRET") && !String(describing: picks).contains("PRIVATE"), "No notes or precise places")
        settings.feedback = ["IT": false, "ES": true]
        let personalized = TravelSuggestions.ranked(preferences: settings, visits: [], seed: 4)
        check(!personalized.contains { $0.id == "IT" }, "Feedback excludes passes")
        check(personalized.first?.themes.contains(.food) == true, "Selected interests influence fallback")
        check(personalized.contains { $0.reason.contains("pick of Spain") }, "Feedback influences similar picks")
        let favorites = TravelSuggestions.ranked(preferences: SuggestionPreferences(), visits: [TravelVisit(countryId: "JP")],
                                                  personalOrder: ["JP"], seed: 4)
        check(favorites.first?.reason.contains("Japan, your No. 1 country") == true, "Top ranked destinations guide recommendations")
        check(!favorites.contains { $0.id == "JP" }, "Ranking never suggests the visited country again")
        let full = ids.map { TravelVisit(countryId: $0) }
        check(TravelSuggestions.ranked(preferences: settings, visits: full, seed: 4).isEmpty, "All destinations visited")
        let japan = CountryRepository.country(id: "JP")!
        let choices = japan.historicalFacts.map { SuggestedStory(country: japan, fact: $0) }
        check(SuggestedStory.selection("1", options: choices)?.fact == choices[0].fact, "AI can only pick a source")
        for bad in ["", "0", "51", "1. Extra prose", "FREE", "-1"] {
            check(SuggestedStory.selection(bad, options: choices) == nil, "Discard ungrounded output")
        }
        print("Passed \(count) travel suggestion checks")
    }
}
