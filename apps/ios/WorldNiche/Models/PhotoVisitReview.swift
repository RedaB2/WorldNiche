import Foundation

/// The user's choices for this scan only. A country can have several hints
/// but an old visit may receive just one explicit date correction.
struct PhotoVisitReview {
    private(set) var hints = [PhotoCountryHint]()
    private(set) var chosen = Set<String>()
    private(set) var dates = [String: DateComponents]()
    private(set) var updates = [String: TravelVisit]()
    private var eligible = [String: TravelVisit]()
    private var reviewed = [String: [TravelVisit]]()
    private var groups = [String: [String]]()

    var offersUpdates: Bool { !eligible.isEmpty }

    init() {}

    init(hints: [PhotoCountryHint], visits: [TravelVisit], conflicts: [TravelVisit]) {
        let blocked = Set(conflicts.map(\.countryId))
        reviewed = Dictionary(grouping: visits, by: \.countryId)
        for hint in hints where !blocked.contains(hint.country) {
            let existing = reviewed[hint.country] ?? []
            guard !existing.isEmpty else { self.hints.append(hint); continue }
            let observed = PhotoVisitWindow(observations: hint.dates)
            if !existing.contains(where: { PhotoVisitWindow.mayOverlap($0.photoWindow, observed) }) {
                self.hints.append(hint)
                continue
            }
            // Older imports can be undated or have just a year. Never guess
            // which Journal entry to edit when there is more than one.
            guard existing.count == 1, let original = existing.first else { continue }
            let dates = hint.dates.filter { original.canRefineDate(with: $0) }
            guard !dates.isEmpty else { continue }
            eligible[hint.id] = original
            self.hints.append(PhotoCountryHint(country: hint.country, count: hint.count, dates: dates,
                                               index: hint.index, evidence: hint.evidence))
        }
        groups = Dictionary(grouping: self.hints, by: \.country).mapValues { $0.map(\.id).reversed() }
    }

    // Keep even same-month suggestions distinguishable by chronological order.
    func position(of hint: PhotoCountryHint) -> (number: Int, count: Int)? {
        guard let ids = groups[hint.country], ids.count > 1, let index = ids.firstIndex(of: hint.id) else { return nil }
        return (index + 1, ids.count)
    }

    func original(for hint: PhotoCountryHint) -> TravelVisit? {
        if let update = updates[hint.id] { return update }
        guard let visit = eligible[hint.id], !updates.values.contains(visit) else { return nil }
        return visit
    }

    func alreadyLogged(_ country: String) -> Bool { reviewed[country] != nil }

    mutating func toggle(_ hint: PhotoCountryHint) {
        if chosen.insert(hint.id).inserted {
            updates[hint.id] = original(for: hint)
            dates[hint.id] = hint.suggestedDate
        } else {
            chosen.remove(hint.id)
            dates[hint.id] = nil
            // Deselect dependent additions rather than silently relabeling
            // one of them as the update to the existing visit.
            if let original = updates.removeValue(forKey: hint.id) {
                for (id, visit) in eligible where visit.id == original.id {
                    chosen.remove(id)
                    dates[id] = nil
                }
            }
        }
    }

    mutating func chooseDate(_ date: DateComponents?, for id: String) {
        guard chosen.contains(id), date != nil || updates[id] == nil else { return }
        dates[id] = date
    }

    @MainActor
    func save(to travel: TravelStore, owner: UUID?) -> Bool {
        let visits = hints.filter { chosen.contains($0.id) }.map { hint in
            let date = dates[hint.id]
            return TravelVisit(id: updates[hint.id]?.id ?? UUID(), countryId: hint.country,
                               year: date?.year, month: date?.month, day: date?.day)
        }
        return !visits.isEmpty && travel.addSelectedCountries(visits, for: owner, reviewed: reviewed) == visits.count
    }
}

extension TravelVisit {
    /// When its photos were taken, on the country's own calendar rather than this phone's.
    var photoDates: DateInterval? {
        guard let year else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let first = calendar.date(from: DateComponents(year: year, month: month ?? 1, day: day ?? 1)),
              let last = calendar.date(byAdding: day == nil ? (month == nil ? .year : .month) : .day,
                                       value: day == nil ? 1 : max(1, durationDays ?? 1), to: first) else { return nil }
        return PhotoCalendar.shared?.interval(from: first, to: last, in: countryId)
    }
}
