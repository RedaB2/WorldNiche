import SwiftUI

struct VisitEditor: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    private enum Field { case city, days, memory }
    @FocusState private var field: Field?
    @State private var workspaceID: UUID?
    @State private var draft: TravelVisit
    @State private var days: String
    @State private var date: Date
    @State private var precision: Precision
    @State private var chooseCountry = false
    @State private var confirmDelete = false
    @State private var failed = false
    @State private var saving = false
    @State private var stars: TravelStore.StarsEdit = .keep
    @State private var pendingPhotos: [Data] = []
    @State private var choice = PhotoChoice()
    @State private var savedVisit: TravelVisit?
    private let reminderSince: Date?
    private let earlierReminderEntry: Date?
    private let didSave: ((TravelVisit) -> Void)?
    private let original: TravelVisit?
    private let initial: TravelVisit
    private let calendar = TravelVisit.tripCalendar

    /// Folding or unfolding the phone replaces every open sheet with a new one.
    /// Unsaved changes wait here for the editor that takes over.
    private struct Unsaved {
        let editor: UUID, workspaceID: UUID?, reminderSince: Date?, original: TravelVisit?
        let draft: TravelVisit, days: String, date: Date, precision: Precision
        let stars: TravelStore.StarsEdit, photos: [Data], choice: PhotoChoice, savedVisit: TravelVisit?
    }
    private static var unsaved: Unsaved?
    @State private var editor = UUID()
    /// Set when the person or the app closes the editor on purpose.
    @State private var closed = false

    private enum Precision: String, CaseIterable {
        case unknown = "Unknown", year = "Year", month = "Month", day = "Day"
    }

    init(country: Country? = nil, editing: TravelVisit? = nil, reminderSince: Date? = nil, didSave: ((TravelVisit) -> Void)? = nil) {
        self.reminderSince = reminderSince
        // The notification route is consumed as soon as the editor opens.
        // Snapshot its exception before the queue retires that stop.
        if reminderSince != nil, let country {
            earlierReminderEntry = PostVisitReminders.shared.earlierReminderEntry(countryID: country.id)
        } else {
            earlierReminderEntry = nil
        }
        self.didSave = didSave
        let start = editing ?? TravelVisit(countryId: country?.id ?? "")
        original = editing
        initial = start
        _draft = State(initialValue: start)
        _days = State(initialValue: start.durationDays.map(String.init) ?? "")
        _precision = State(initialValue: start.day != nil ? .day : start.month != nil ? .month : start.year != nil ? .year : .unknown)
        let parts = DateComponents(year: start.year, month: start.month ?? 1, day: start.day ?? 1)
        _date = State(initialValue: start.year == nil ? Date.now : Calendar(identifier: .gregorian).date(from: parts) ?? .now)
    }

    private var alreadyLogged: Bool {
        guard let reminderSince, savedVisit == nil, draft.countryId == initial.countryId else { return false }
        return social.travel.visits.contains {
            $0.countryId == draft.countryId && $0.createdAt >= reminderSince.timeIntervalSince1970
                && Date(timeIntervalSince1970: $0.createdAt) != earlierReminderEntry
        }
    }

    private var candidate: TravelVisit {
        var result = draft
        result.year = precision == .unknown ? nil : calendar.component(.year, from: date)
        result.month = precision == .day || precision == .month ? calendar.component(.month, from: date) : nil
        result.day = precision == .day ? calendar.component(.day, from: date) : nil
        result.durationDays = days.isEmpty ? nil : Int(days) ?? 0
        return result
    }

    /// Stars belong to the country, so every visit to it shows the same ones.
    private var currentStars: Int? {
        if case .set(let value) = stars { return value }
        return social.travel.countries.first { $0.id == draft.countryId }?.stars
    }

    var body: some View {
        content
        .onChange(of: social.travel.workspaceID) { close() }
        .onChange(of: social.deletionPending) { if social.deletionPending { close() } }
        .onDisappear(perform: keep)
    }

    private var hasChanges: Bool { candidate != initial || stars != .keep || !pendingPhotos.isEmpty }

    private func close() {
        closed = true
        dismiss()
    }

    private func keep() {
        guard !closed, hasChanges || choice.isOpen else { return }
        Self.unsaved = Unsaved(editor: editor, workspaceID: workspaceID, reminderSince: reminderSince, original: original,
                               draft: draft, days: days, date: date, precision: precision,
                               stars: stars, photos: pendingPhotos, choice: choice, savedVisit: savedVisit)
    }

    private func resume() {
        guard let last = Self.unsaved else { return }
        guard last.workspaceID == workspaceID else { Self.unsaved = nil; return }
        // Only for the same visit, unchanged since, or the same new one.
        guard last.original == original, last.reminderSince == reminderSince,
              original != nil || initial.countryId.isEmpty || last.draft.countryId == initial.countryId else { return }
        Self.unsaved = nil
        // This editor was only covered. It still has everything.
        guard last.editor != editor else { return }
        draft = last.draft
        days = last.days
        date = last.date
        precision = last.precision
        stars = last.stars
        pendingPhotos = last.photos
        choice = last.choice
        savedVisit = last.savedVisit
    }

    private var content: some View {
        NavigationStack {
            Form {
                Section {
                    if let country = CountryRepository.country(id: draft.countryId) {
                        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                             : AnyLayout(HStackLayout())
                        layout {
                            HStack(alignment: .firstTextBaseline) {
                                Text(country.flag).font(.title).accessibilityHidden(true)
                                Text(country.name).font(.title2).fontDesign(.serif).foregroundStyle(Palette.pine)
                                    .fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if original == nil {
                                Button("Change") { chooseCountry = true }.font(.subheadline)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    } else {
                        Button("Choose a country", systemImage: "globe") { chooseCountry = true }
                            .accessibilityIdentifier("pickVisitCountry")
                    }
                    TextField("City or place (optional)", text: $draft.city)
                        .focused($field, equals: .city).submitLabel(.done)
                        .accessibilityIdentifier("visitCity")
                    if draft.city.unicodeScalars.count > 120 {
                        Text("Shorten the place name to 120 characters.").font(.caption).foregroundStyle(Palette.clay)
                    }
                    dateFields
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                         : AnyLayout(HStackLayout())
                    layout {
                        Text("Days")
                        TextField("Optional", text: $days)
                            .multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing)
                            .keyboardType(.numberPad).focused($field, equals: .days)
                            .accessibilityLabel("Days").accessibilityIdentifier("visitDuration")
                    }
                    if !days.isEmpty && !(1...36500).contains(Int(days) ?? 0) {
                        Text("Enter 1 to 36,500 days.").font(.caption).foregroundStyle(Palette.clay)
                    }
                } header: {
                    PaperSectionTitle("Visit details")
                } footer: {
                    if alreadyLogged {
                        Text("Already logged. Use Log visit in Passport for another trip.")
                    }
                }
                .paperRows()
                Section {
                    AddPhotosButton(visit: candidate,
                        limit: TravelPhotoStore.limit - social.travel.photos.items(for: draft.id).count - pendingPhotos.count,
                        choice: $choice) { data in
                        pendingPhotos.append(data)
                        return true
                    }
                    if !pendingPhotos.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(pendingPhotos.indices, id: \.self) { index in
                                    if let photo = UIImage(data: pendingPhotos[index]) {
                                        Image(uiImage: photo).resizable().scaledToFill().frame(width: 90, height: 90)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                            .overlay(alignment: .topTrailing) {
                                                Button("Remove photo", systemImage: "xmark.circle.fill") {
                                                    pendingPhotos.remove(at: index)
                                                }.labelStyle(.iconOnly).buttonStyle(.plain)
                                                    .foregroundStyle(.white, .black.opacity(0.65)).padding(6)
                                            }
                                    }
                                }
                            }
                        }
                    }
                }.paperRows()
                Section {
                    CountryStars(stars: currentStars) { stars = .set($0) }
                        .frame(maxWidth: .infinity)
                } header: {
                    Text("Your stars for this country")
                } footer: {
                    if social.sharesStars, !social.travel.hasSharedStars { Text(CountryStars.note) }
                }.paperRows()
                Section("Cost") {
                    Picker("What you spent", selection: $draft.budget) {
                        Text("Skip").tag(Int?.none)
                        ForEach(1...3, id: \.self) { tier in
                            Text(String(repeating: "$", count: tier)).tag(Int?.some(tier))
                        }
                    }.pickerStyle(.segmented)
                }.paperRows()
                Section("Highlights") {
                    let column = type.isAccessibilitySize ? GridItem(.flexible()) : GridItem(.adaptive(minimum: 125))
                    LazyVGrid(columns: [column], alignment: .leading) {
                        ForEach(TravelStyle.allCases) { style in
                            let active = draft.styles.contains(style.rawValue)
                            Button {
                                if active { draft.styles.removeAll { $0 == style.rawValue } }
                                else { draft.styles.append(style.rawValue) }
                            } label: {
                                Label(style.rawValue, systemImage: style.symbol)
                                    .font(.subheadline.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(active ? .white : Palette.pine)
                                    .background(active ? Palette.forest : Palette.paper, in: RoundedRectangle(cornerRadius: 14))
                            }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                                .accessibilityIdentifier("visitStyle_\(style.rawValue)")
                        }
                    }
                }.paperRows()
                Section {
                    TextField("A moment to keep…", text: $draft.memory, axis: .vertical)
                        .focused($field, equals: .memory)
                        .lineLimit(3...10).accessibilityIdentifier("visitMemory")
                } header: { Text("Private memory") } footer: {
                    if draft.memory.unicodeScalars.count > 3600 {
                        Text("\(draft.memory.unicodeScalars.count) of 4,000 characters")
                            .foregroundStyle(draft.memory.unicodeScalars.count > 4000 ? Palette.clay : Palette.muted)
                    }
                }.paperRows()
                if original != nil {
                    Button("Delete visit", role: .destructive) { confirmDelete = true }
                        .accessibilityIdentifier("deleteVisit").paperRows()
                }
            }
            .accessibilityIdentifier("visitForm")
            .scrollDismissesKeyboard(.interactively)
            .paperList()
            .navigationTitle(original == nil ? "Log visit" : "Edit visit")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    if field == .days || field == .memory {
                        Spacer()
                        Button("Done") { field = nil }.accessibilityIdentifier("visitKeyboardDone")
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close() }.accessibilityIdentifier("cancelVisit")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { commit(deleting: false) }
                        .disabled(saving || alreadyLogged || !candidate.isValid() || social.deletionPending)
                        .accessibilityIdentifier("saveVisit")
                }
            }
            .sheet(isPresented: $chooseCountry) {
                DiscoveryLibrary(picking: true) { country in
                    // The stars belong to the country they were chosen for.
                    if draft.countryId != country.id { stars = .keep }
                    draft.countryId = country.id
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .onAppear {
                if workspaceID == nil { workspaceID = social.travel.workspaceID }
                resume()
            }
            .alert("Delete this visit?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { commit(deleting: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(social.travel.removal(of: draft).warning)
            }
            .alert("Couldn’t save changes", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(savedVisit != nil ? "The visit was saved. Some photos are still here. Free up storage and save again." : social.travel.errorMessage ?? "Reopen this visit and try again.")
            }
        }
    }

    @ViewBuilder private var dateFields: some View {
        Picker("Travel date", selection: $precision) {
            ForEach(Precision.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.accessibilityIdentifier("visitPrecision")
        if precision == .day {
            DatePicker("Visit date", selection: $date, in: ...max(date, Date.now), displayedComponents: .date)
                .environment(\.calendar, calendar)
        } else if precision != .unknown {
            let currentYear = calendar.component(.year, from: Date.now)
            let year = calendar.component(.year, from: date)
            let lastMonth = year == currentYear ? calendar.component(.month, from: Date.now) : 12
            Picker("Year", selection: Binding(get: { year }, set: { changeDate(year: $0, month: calendar.component(.month, from: date)) })) {
                ForEach((min(1900, year)...currentYear).reversed(), id: \.self) { Text(String($0)).tag($0) }
            }
            if precision == .month {
                Picker("Month", selection: Binding(get: { calendar.component(.month, from: date) },
                                                   set: { changeDate(year: year, month: $0) })) {
                    ForEach(1...lastMonth, id: \.self) { Text(calendar.monthSymbols[$0 - 1]).tag($0) }
                }
            }
        }
    }

    private func changeDate(year: Int, month: Int) {
        if let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)) {
            date = min(first, .now)
        }
    }

    private func commit(deleting: Bool) {
        guard !saving, !alreadyLogged, workspaceID == social.travel.workspaceID,
              let owner = social.activeOwner, owner == social.travel.owner else { return }
        saving = true
        defer { saving = false }
        if deleting {
            if let previous = savedVisit ?? original, social.travel.delete(previous) { close() }
            else { failed = true }
            return
        }
        let entry = candidate
        guard social.travel.save(entry, replacing: savedVisit ?? original, stars: stars) else { failed = true; return }
        if let reminderSince, entry.countryId == initial.countryId, original == nil, savedVisit == nil {
            PostVisitReminders.shared.recordedReminder(countryID: entry.countryId, since: reminderSince,
                                                      createdAt: Date(timeIntervalSince1970: entry.createdAt))
        }
        // The saved visit carries the country’s stars. Compare against that if photos need another try.
        savedVisit = social.travel.visits.first { $0.id == entry.id }
        stars = .keep
        didSave?(entry)
        while let next = pendingPhotos.first {
            guard social.travel.photos.add(next, to: entry.id) else { failed = true; return }
            pendingPhotos.removeFirst()
        }
        close()
    }
}
