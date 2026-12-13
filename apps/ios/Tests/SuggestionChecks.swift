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
        let topics = TravelTopic.byCountry
        check(Set(topics.keys) == ids && Set(topics.values.map(\.phrase)).count == ids.count,
              "Every country has its own editorial subject")
        check(CountryRepository.countries.allSatisfy { country in
            country.historicalFacts.contains { $0.id == topics[country.id]?.source }
        }, "Every subject points to a real bundled source in the same country")
        var opened = false
        let visit = TravelVisit(countryId: "FR", rating: 5, styles: ["Music"], memory: "SECRET", city: "PRIVATE")
        func read() -> [TravelVisit] { opened = true; return [visit] }
        let low = ReviewSignal(count: 8, rating: 4, affordable: 5, moderate: 2, pricey: 0)
        let high = ReviewSignal(count: 8, rating: 4, affordable: 0, moderate: 1, pricey: 7)
        let cold = TravelSuggestions.ranked(preferences: nil, visits: read(), evidence: ["FR": low], seed: 1)
        let discovery = TravelSuggestions.discoveryIDs(seed: 1)
        check(discovery.count == 48 && Set(discovery).count == discovery.count, "Six disjoint discovery lists")
        check(cold.prefix(discovery.count).map(\.id) == discovery, "Use the shared model order before any setup")
        check(TravelSuggestions.discoveryIDs(seed: 2).first == discovery[8], "Rotate lists without re-scoring them")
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

        let legacy = Data(#"{"interests":["Food"],"budget":1,"feedback":{"IT":false,"ES":true}}"#.utf8)
        check(SuggestionPreferences.read(legacy) == settings, "Existing preferences survive without quiz answers")
        let invalid = SuggestionPreferences(answers: [.roam, .roam, .social, .wild])
        check(SuggestionPreferences.read(try JSONEncoder().encode(invalid)) == nil, "Reject an invalid quiz sequence")
        let paths = TravelQuestion.all.reduce([[TravelChoice]()]) { partial, question in
            partial.flatMap { answer in question.choices.map { answer + [$0] } }
        }
        check(Set(paths).count == 16 && paths.count == TravelPersona.all.count, "Four meaningful tradeoffs")
        var names: Set<String> = []
        var firstPicks: Set<String> = []
        for path in paths {
            let profile = SuggestionPreferences(interests: [.food, .history], answers: path)
            guard let persona = profile.persona else { preconditionFailure("Missing persona") }
            check(names.insert(persona.title).inserted, "Every path has a distinct persona")
            check(SuggestionPreferences.read(try JSONEncoder().encode(profile)) == profile, "Save and edit a persona")
            let matches = TravelSuggestions.ranked(preferences: profile, visits: [], seed: 5)
            check(firstPicks.insert(matches[0].id).inserted, "Different results despite identical interests and zero trips")
            check(Set(matches.prefix(3).map(\.id)) == Set(persona.outings.keys), "The first three ideas fit the full scenario")
            check(persona.outings.allSatisfy { topics[$0.key]?.phrase == $0.value.subject },
                  "Each outing and source belong to the same destination")
            check(matches.prefix(3).allSatisfy { $0.reason == persona.outings[$0.id]?.invitation },
                  "Each outing has a concrete editorial reason")
            check(matches.dropFirst(3).allSatisfy { $0.reason.contains(topics[$0.id]!.phrase) },
                  "All other invitations use the country’s own subject")
            check(matches.allSatisfy { $0.reason.count < 110 }, "Keep every scenario concise")
        }

        let local = SuggestionPreferences()
        let waiting = TravelSuggestions.ranked(preferences: local, visits: [], useDiscovery: true, seed: 1)
        check(waiting.prefix(48).map(\.id) == discovery, "Empty profiles keep general picks while waiting")
        let excluded = SuggestionPreferences(feedback: [discovery[1]: false])
        let blended = TravelSuggestions.ranked(preferences: excluded, visits: [TravelVisit(countryId: discovery[0])],
            modelIDs: [discovery[7]], useDiscovery: true, seed: 1)
        check(blended.prefix(2).map(\.id) == [discovery[7], discovery[2]] && blended.count == 193,
              "Personal picks lead, then shared picks without repeats, visits or passes")
        let unscored = TravelVisit(countryId: "JP")
        let single = TravelSuggestions.ranked(preferences: local, visits: [unscored], seed: 7)
        check(single.first?.reason.contains("visit to Japan") == true, "An unscored trip is enough to personalize")
        let other = TravelVisit(countryId: "FR")
        let returns = TravelSuggestions.ranked(preferences: local, visits: [other, unscored, unscored], seed: 7)
        check(returns.first?.reason.contains("return trips to Japan") == true, "Recognize a return trip")
        let poor = TravelVisit(countryId: "JP", rating: 1)
        let negative = TravelSuggestions.ranked(preferences: local, visits: [other, poor, poor], seed: 7)
        check(negative.first?.reason.contains("visit to France") == true, "Poorly rated repeats are no endorsement")
        let shared = ["History", "Food"]
        let contrasting = [TravelVisit(countryId: "JP", styles: shared + ["Nature"]),
                           TravelVisit(countryId: "FR", styles: shared + ["Music"])]
        func firstBetween(_ order: [String]) -> String? {
            TravelSuggestions.ranked(preferences: local, visits: contrasting, personalOrder: order, seed: 7)
                .first(where: { ["CR", "JM"].contains($0.id) })?.id
        }
        check(firstBetween(["JP", "FR"]) == "CR" && firstBetween(["FR", "JP"]) == "JM",
              "Distinguishing highlights of the favorite break a shared-interest tie")

        let curator = SuggestionPreferences(feedback: ["IT": false], answers: [.linger, .plan, .quiet, .streets])
        let remote = ["ZZ", "FR", "IT", "JP", "JP", "AU"]
        let assisted = TravelSuggestions.ranked(preferences: curator, visits: [visit], modelIDs: remote, seed: 1)
        check(Array(assisted.prefix(2).map(\.id)) == ["JP", "AU"], "Eligible model picks lead in order")
        check(assisted.count == 193 && Set(assisted.map(\.id)) == ids.subtracting(["IT", "FR"]),
              "Never display unknown, duplicate, visited or passed IDs, even from a stale response")
        check(assisted[0].reason.contains("Shirakawa-go") && !assisted[0].reason.contains("group") &&
              assisted[1].reason.contains("Sydney’s Opera House"), "Use a fitting invitation even outside this persona’s examples")
        let regular = SuggestionPreferences(answers: [.linger, .wander, .quiet, .streets])
        let social = SuggestionPreferences(answers: [.roam, .plan, .social, .wild])
        let ideas = ["SI", "CN", "FI", "HT", "ST", "ME"]
        let quietPicks = TravelSuggestions.ranked(preferences: regular, visits: [], modelIDs: ideas, seed: 1)
        let groupPicks = TravelSuggestions.ranked(preferences: social, visits: [], modelIDs: ideas, seed: 1)
        check(quietPicks[0].reason.contains("Slovenia’s bobbin lace") &&
              quietPicks[1].reason.contains("terracotta army"), "Give model picks concrete, grounded subjects")
        check(zip(quietPicks, groupPicks).prefix(ideas.count).allSatisfy { $0.id == $1.id && $0.reason != $1.reason },
              "The same destinations get different invitations for solo or social travelers")
        let historian = TravelSuggestions.ranked(preferences: SuggestionPreferences(interests: [.history]),
                                                visits: [], modelIDs: ["CN"], seed: 1)
        check(historian.first?.reason.contains("history of the Qin emperor’s terracotta army") == true,
              "Connect an interest to a concrete subject without the quiz")
        check(TravelSuggestions.ranked(preferences: nil, visits: read(), modelIDs: remote, seed: 1) == cold && !opened,
              "Discard any stale model order after reset without opening the journal")
        var revised = curator
        revised.feedback["JP"] = false
        let filtered = TravelSuggestions.ranked(preferences: revised, visits: [visit], modelIDs: remote, seed: 1)
        check(filtered.first?.id == "AU" && !filtered.contains { $0.id == "JP" }, "Apply feedback immediately")

        var deck = DiscoveryDeck()
        check(deck.draw(from: []) == nil, "An empty deck ends cleanly")
        check(deck.draw(from: assisted, excluding: "JP")?.id == "AU", "Avoid the current globe selection")
        check(deck.draw(from: filtered)?.id != "AU", "No immediate repeat when the shortlist changes")
        let pair = Array(assisted.prefix(2))
        let spins = (0..<6).compactMap { _ in deck.draw(from: pair)?.id }
        check(spins.count == 6 && zip(spins, spins.dropFirst()).allSatisfy { $0 != $1 },
              "Never repeat across a cycle boundary with two eligible countries")
        check(deck.draw(from: [pair[0]], excluding: "JP")?.id == "JP", "A single option stays reachable")
        deck = DiscoveryDeck()
        let draws = (0..<assisted.count).compactMap { _ in deck.draw(from: assisted)?.id }
        check(draws == assisted.map(\.id), "Do not repeat within a deck or skip the offline tail")

        let japan = CountryRepository.country(id: "JP")!
        let choices = japan.historicalFacts.map { SuggestedStory(country: japan, fact: $0) }
        check(SuggestedStory.selection("1", options: choices)?.fact == choices[0].fact, "AI can only pick a source")
        for bad in ["", "0", "51", "1. Extra prose", "FREE", "-1"] {
            check(SuggestedStory.selection(bad, options: choices) == nil, "Discard ungrounded output")
        }
        print("Passed \(count) travel suggestion checks")
    }
}
