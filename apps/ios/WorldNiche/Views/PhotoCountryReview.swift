import SwiftUI
import PhotosUI

struct PhotoCountryReview: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var session = PhotoImportSession()
    @State private var anchor = UIView()
    @State private var editing: PhotoCountryHint?
    @State private var manual = false
    @State private var manualSave: UUID?
    let completed: () -> Void

    private var travel: TravelStore { social.travel }
    private var reviewing: Bool { session.stage == .review && !session.review.hints.isEmpty }

    var body: some View {
        content
        .onChange(of: social.travel.workspaceID) { dismiss() }
        .onChange(of: social.deletionPending) { if social.deletionPending { dismiss() } }
    }

    private var content: some View {
        NavigationStack {
            GeometryReader { geometry in
                let wide = geometry.size.width >= 740 && !type.isAccessibilitySize
                ScrollView {
                    if reviewing {
                        review(wide: wide)
                        if type.isAccessibilitySize { confirmation }
                    } else {
                        introduction(wide: wide)
                            .frame(minHeight: max(0, geometry.size.height - 48))
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(Palette.paper)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if reviewing && !type.isAccessibilitySize { confirmation }
                }
            }
            .navigationTitle("Find visits in Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        session.close()
                        dismiss()
                    }.accessibilityIdentifier("cancelPhotoReview")
                }
            }
            .background(PickerHost(anchor: anchor).frame(width: 1, height: 1).allowsHitTesting(false))
            .sheet(isPresented: $manual, onDismiss: {
                if manualSave == travel.workspaceID { finish() }
            }) { VisitEditor { _ in manualSave = travel.workspaceID } }
            .sheet(item: $editing) { hint in
                if session.stage == .review, session.review.chosen.contains(hint.id) {
                    PhotoDateChoices(hint: hint, selected: session.review.dates[hint.id],
                                     original: session.review.updates[hint.id]) { date in
                        session.chooseDate(date, for: hint.id)
                        editing = nil
                    }
                    .privacySensitive()
                    .opacity(phase == .active ? 1 : 0)
                }
            }
            .onChange(of: session.stage) { if session.stage != .review { editing = nil } }
            .onAppear { session.open(travel, active: phase == .active) }
            .onChange(of: phase) { session.phaseChanged(phase, travel: travel) }
            .onDisappear { session.close() }
            .privacySensitive()
            .opacity(phase == .active || !reviewing ? 1 : 0)
        }
    }

    private func introduction(wide: Bool) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: 24))
        return layout {
            VStack(spacing: 12) {
                ZStack {
                    ForEach(0..<3) { index in
                        let colors = [Palette.clay, Palette.forest, Color(red: 0.13, green: 0.39, blue: 0.37)]
                        let symbols = ["mountain.2.fill", "globe.europe.africa.fill", "sun.horizon.fill"]
                        RoundedRectangle(cornerRadius: 16)
                            .fill(colors[index])
                            .overlay {
                                Image(systemName: symbols[index])
                                    .font(.system(size: 36)).foregroundStyle(PassportMap.gold)
                            }
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white, lineWidth: 4))
                            .frame(width: 96, height: 104)
                            .rotationEffect(.degrees(Double(index - 1) * 13))
                            .offset(x: CGFloat(index - 1) * 65, y: index == 1 ? -8 : 0)
                            .zIndex(index == 1 ? 1 : 0)
                    }
                }.frame(height: 132).accessibilityHidden(true)
                Text(title)
                    .scaledFont(size: 33, design: .serif).tracking(-0.8)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("photoReviewTitle")
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Palette.pine)
            }.frame(maxWidth: .infinity)
            VStack(spacing: 17) {
                Text(detail).font(.body).foregroundStyle(Palette.pine)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                controls
            }.frame(maxWidth: .infinity)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: wide ? 830 : 446)
        .padding(.horizontal, 26).padding(.vertical, 20)
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        switch session.access {
        case .denied: return "Photos access is off"
        case .restricted: return "Photos access is restricted"
        default: break
        }
        switch session.stage {
        case .authorizing: return "Choose your photos"
        case .managing: return "Update your selection"
        case .scanning: return "Finding places…"
        case .interrupted: return "Let’s start fresh"
        case .unavailable: return "Your Journal is catching up"
        case .review:
            if session.total == 0 { return "No photos to check" }
            return session.located == 0 ? "No location clues" : "No new visits found"
        case .welcome: return travel.visits.isEmpty ? "Where have you been?" : "Find more places"
        }
    }

    private var detail: String {
        switch session.access {
        case .denied: return "Choose photos in Settings to look for countries, or add a visit yourself."
        case .restricted: return "This device doesn’t allow photo access. You can still add visits yourself."
        default: break
        }
        switch session.stage {
        case .unavailable: return "Finish syncing your Journal before reviewing visits."
        case .interrupted: return "Access changed or the scan stopped. Check again for a fresh list."
        case .scanning: return "Checking photo locations on this device."
        case .authorizing, .managing: return "Only photos you allow will be checked."
        case .review:
            if session.total == 0 { return "Choose photos with saved locations or log a visit by hand." }
            if session.located == 0 { return "These photos have no saved locations. You can still log a visit." }
            return "We skip visits that may already be in Journal and locations we can’t match. You can log a missing trip by hand."
        case .welcome:
            return "Choose photos or allow your library. WorldNiche checks dates and locations on this device to find visits, including return trips."
        }
    }

    @ViewBuilder private var controls: some View {
        if session.stage == .scanning || session.stage == .authorizing || session.stage == .managing {
            if session.total > 0 {
                ProgressView(value: Double(session.checked), total: Double(session.total)) {
                    Text("\(session.checked) of \(session.total) photos").font(.subheadline)
                }.tint(Palette.clay)
            } else { ProgressView() }
        } else {
            if session.stage == .welcome && session.access != .denied && session.access != .restricted {
                Text("Only the countries and dates you confirm sync to your account. The scan never attaches or uploads photos.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.leading)
            }
            if session.access == .denied {
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: settings).buttonStyle(.bordered)
                }
            } else if session.access != .restricted {
                if session.access == .limited { manage }
                Button {
                    session.begin(travel)
                } label: {
                    Label(session.stage == .welcome ? "Find visits" : "Check again",
                          systemImage: "photo.on.rectangle.angled")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .foregroundStyle(.white).font(.headline)
                }
                .buttonStyle(.borderedProminent).tint(Palette.forest)
                .accessibilityIdentifier("scanPhotoCountries")
            }
            Button("Log a visit manually", systemImage: "pencil") {
                manualSave = nil
                manual = true
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("photoManualVisit")
        }
    }

    private var manage: some View {
        Button("Manage selected photos", systemImage: "photo.badge.plus") {
            session.manage({ finished in
                guard var presenter = anchor.window?.rootViewController else { session.interrupt(); return }
                while let presented = presenter.presentedViewController { presenter = presented }
                PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: presenter) { _ in
                    Task { @MainActor in finished() }
                }
            }, travel: travel)
        }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
            .accessibilityIdentifier("manageSelectedPhotos")
    }

    private func review(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Which visits should we save?")
                .scaledFont(size: 30, design: .serif).tracking(-0.6).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("photoReviewHeading")
            Text(session.review.offersUpdates
                 ? "To update a visit, choose the matching trip first. Then select any other visits you remember. Tap a date to change it."
                 : "Choose each trip you remember and tap a date to change it. Skip stopovers and visits already in Journal.")
                .font(.subheadline).foregroundStyle(Palette.muted)
            if session.access == .limited { manage }
            let column = GridItem(.flexible(), spacing: 14, alignment: .top)
            LazyVGrid(columns: wide ? [column, column] : [column], spacing: 12) {
                ForEach(session.review.hints) { hint in
                    if let country = CountryRepository.country(id: hint.country) {
                        row(hint, country: country)
                    }
                }
            }.padding(.top, 4)
        }
        .foregroundStyle(Palette.pine)
        .frame(maxWidth: 880, alignment: .leading).padding(20)
        .frame(maxWidth: .infinity)
    }

    private func row(_ hint: PhotoCountryHint, country: Country) -> some View {
        let selected = session.review.chosen.contains(hint.id)
        let original = session.review.original(for: hint)
        let date = selected ? session.review.dates[hint.id] : hint.suggestedDate
        let photos = hint.count == 1 ? "1 photo" : "\(hint.count) photos"
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                session.toggle(hint)
            } label: {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                     : AnyLayout(HStackLayout(spacing: 14))
                layout {
                    HStack {
                        Text(country.flag).font(.title).accessibilityHidden(true)
                        if type.isAccessibilitySize { Spacer(); selectionMark(selected) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if let position = session.review.position(of: hint) {
                            Text("Visit \(position.number) of \(position.count)").font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.muted)
                        }
                        Text(country.name).scaledFont(size: 22, design: .serif)
                        if let original {
                            Label("Update existing visit · \(original.travelDate)", systemImage: "calendar.badge.plus")
                                .font(.footnote.weight(.medium))
                        } else if session.review.alreadyLogged(hint.country) {
                            Text("Add another visit").font(.footnote.weight(.medium))
                        }
                        if hint.evidence == .gap {
                            Text("Long gap in photos. Separate trip?")
                                .font(.footnote).foregroundStyle(Palette.clay)
                        }
                        Text(selected ? photos : "\(photos) · \(photoDateLabel(date))")
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                    if !type.isAccessibilitySize { Spacer(minLength: 0); selectionMark(selected) }
                }
                .padding(16).contentShape(Rectangle())
                .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("photoCountry_\(hint.id)")
            .sensoryFeedback(.selection, trigger: selected)
            if selected {
                Divider().padding(.horizontal, 16)
                Button {
                    editing = hint
                } label: {
                    HStack {
                        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                             : AnyLayout(HStackLayout())
                        layout {
                            Text("Visit date")
                            if !type.isAccessibilitySize { Spacer() }
                            Text(date == nil ? "Add date" : photoDateLabel(date)).fontWeight(.semibold)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .font(.subheadline).frame(minHeight: 46)
                    .padding(.vertical, type.isAccessibilitySize ? 12 : 0)
                    .padding(.horizontal, 16).contentShape(Rectangle()).multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Visit date for \(country.name)")
                .accessibilityValue(photoDateLabel(date))
                .accessibilityIdentifier("photoDate_\(hint.id)")
            }
        }
        .background(selected ? Palette.pine.opacity(0.07) : Palette.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(selected ? Palette.pine : Palette.line,
                                                         lineWidth: selected ? 1.5 : 0.7))
    }

    private func selectionMark(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title2).foregroundStyle(selected ? Palette.pine : Palette.muted)
            .contentTransition(.symbolEffect(.replace))
    }

    private var confirmationTitle: String {
        let count = session.review.chosen.count
        let updates = session.review.updates.count
        if updates == 0 { return count == 0 ? "Add selected" : "Add selected (\(count))" }
        if updates == count { return "Update dates (\(updates))" }
        return "Add \(count - updates) · Update \(updates)"
    }

    private var confirmation: some View {
        VStack(spacing: 6) {
            if let error = session.errorMessage { Text(error).foregroundStyle(Palette.clay).font(.footnote) }
            Button {
                guard !social.deletionPending, session.confirm(travel) else { return }
                finish()
            } label: {
                Label(confirmationTitle, systemImage: "checkmark")
                    .font(.headline).foregroundStyle(session.review.chosen.isEmpty ? Palette.pine : .white)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.vertical, type.isAccessibilitySize ? 10 : 0)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(session.review.chosen.isEmpty ? Palette.line : Palette.forest, in: RoundedRectangle(cornerRadius: 26))
            }.buttonStyle(.plain)
                .disabled(session.review.chosen.isEmpty).accessibilityIdentifier("addPhotoCountries")
        }.frame(maxWidth: 490).padding(.horizontal, 20).padding(.vertical, 10)
            .frame(maxWidth: .infinity).background(.regularMaterial)
    }

    private func finish() {
        completed()
        dismiss()
    }
}

private func photoDateLabel(_ date: DateComponents?) -> String {
    TravelVisit.dateLabel(year: date?.year, month: date?.month, day: date?.day)
}

private struct PhotoDateChoices: View {
    @Environment(\.dismiss) private var dismiss
    let hint: PhotoCountryHint
    let selected: DateComponents?
    let original: TravelVisit?
    let choose: (DateComponents?) -> Void
    @State private var manual = Date.now

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DisclosureGroup {
                        DatePicker("Visit date", selection: $manual, in: ...Date.now, displayedComponents: .date)
                            .environment(\.calendar, TravelVisit.tripCalendar)
                        let components = TravelVisit.tripCalendar.dateComponents([.year, .month, .day], from: manual)
                        if let original, !original.canRefineDate(with: components) {
                            Text("Choose a day in \(original.travelDate) to update this visit.")
                                .font(.footnote).foregroundStyle(Palette.clay)
                        } else {
                            Button("Use this date") { choose(components) }
                        }
                    } label: {
                        Label("Enter a date", systemImage: "calendar")
                            .foregroundStyle(Palette.pine)
                    }
                    if original == nil {
                        Button("Leave date unknown", systemImage: "questionmark.circle") { choose(nil) }
                    }
                    if !hint.dates.isEmpty && original?.year == nil {
                        Menu("Save just the year", systemImage: "calendar.badge.clock") {
                            ForEach(Set(hint.dates.compactMap(\.year)).sorted(by: >), id: \.self) { year in
                                Button(String(year)) { choose(DateComponents(year: year)) }
                            }
                        }
                    }
                } header: {
                    PaperSectionTitle("Visit date")
                }
                .paperRows()
                if !hint.dates.isEmpty {
                    Section {
                        ForEach(hint.dates, id: \.self) { date in
                            Button {
                                choose(date)
                            } label: {
                                HStack {
                                    Text(photoDateLabel(date))
                                    Spacer()
                                    if date == selected {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.clay)
                                    }
                                }
                            }
                            .accessibilityAddTraits(date == selected ? .isSelected : [])
                        }
                    } header: {
                        PaperSectionTitle("Dates from Photos")
                    } footer: {
                        Text("Choose a day you were there. A photo date doesn’t establish when you arrived. Where time zones disagree, only the month or year may be known.")
                    }.paperRows()
                }
            }
            .paperList()
            .onAppear {
                if let date = selected ?? hint.suggestedDate, let initial = TravelVisit.tripCalendar.date(from: date) {
                    manual = min(initial, .now)
                }
            }
            .navigationTitle(CountryRepository.country(id: hint.country)?.name ?? "Visit date")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// Present the native limited picker from this sheet's own window on either display.
struct PickerHost: UIViewRepresentable {
    let anchor: UIView
    func makeUIView(context: Context) -> UIView { anchor }
    func updateUIView(_ view: UIView, context: Context) {}
}
