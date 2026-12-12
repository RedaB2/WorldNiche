import SwiftUI
import PhotosUI

struct PhotoCountryReview: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var session = PhotoImportSession()
    @State private var anchor = UIView()
    @State private var manual = false
    @State private var manualSave: UUID?
    let completed: () -> Void

    private var travel: TravelStore { social.travel }
    private var reviewing: Bool { session.stage == .review && !session.hints.isEmpty }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let wide = geometry.size.width >= 740 && !type.isAccessibilitySize
                ScrollView {
                    if reviewing {
                        review(wide: wide)
                    } else {
                        introduction(wide: wide)
                            .frame(minHeight: max(0, geometry.size.height - 48))
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(Palette.paper)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if reviewing { confirmation }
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
            }) { VisitEditor { manualSave = travel.workspaceID } }
            .onAppear { session.open(travel, active: phase == .active) }
            .onChange(of: phase) { session.phaseChanged(phase, travel: travel) }
            .onChange(of: travel.workspaceID) { session.close(); dismiss() }
            .onChange(of: social.deletionPending) { session.close(); dismiss() }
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
            return session.located == 0 ? "No location clues" : "No new countries found"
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
        case .unavailable: return "Finish syncing your visits first so we can skip countries you’ve already logged."
        case .interrupted: return "Access changed or the scan stopped. Check your photos again to review a fresh list."
        case .scanning: return "Checking photo locations on this device."
        case .authorizing, .managing: return "Only photos you allow will be checked."
        case .review:
            if session.total == 0 { return "Choose photos with saved locations or log a visit by hand." }
            if session.located == 0 { return "None of the accessible photos had a saved location. You can still log a visit." }
            return "We skipped countries already in your Journal. Some locations are outside the map or too close to a border."
        case .welcome:
            return "Look for places using the locations and dates saved with photos. Choose a few photos or allow your library. You decide which visits to add."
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
                Label("Checked on this device. No photos are attached. Only confirmed countries and optional years are saved.",
                      systemImage: "lock.fill")
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.leading)
                Text(travel.owner == nil ? "Guest visits stay on this device." : "Confirmed visits sync privately to your account.")
                    .font(.footnote.weight(.medium)).foregroundStyle(Palette.pine)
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
                    Label(session.stage == .welcome ? "Find countries" : "Check again",
                          systemImage: "photo.on.rectangle.angled")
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
            Text("Countries you might have visited")
                .scaledFont(size: 30, design: .serif).tracking(-0.6).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("photoReviewHeading")
            Text("Pick the places you remember. Photos can include stopovers or saved images. Leave the date unknown or choose a year.")
                .font(.subheadline).foregroundStyle(Palette.muted)
            if session.access == .limited { manage }
            let column = GridItem(.flexible(), spacing: 14, alignment: .top)
            LazyVGrid(columns: wide ? [column, column] : [column], spacing: 12) {
                ForEach(session.hints) { hint in
                    if let country = CountryRepository.country(id: hint.id) {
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
        let selected = session.chosen.contains(hint.id)
        let clues = hint.years.prefix(3).map(String.init).joined(separator: ", ") + (hint.years.count > 3 ? "…" : "")
        let photos = hint.count == 1 ? "1 photo" : "\(hint.count) photos"
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                session.toggle(hint.id)
            } label: {
                HStack(spacing: 14) {
                    Text(country.flag).font(.title).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(country.name).scaledFont(size: 22, design: .serif)
                        Text([photos, clues].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(selected ? Palette.pine : Palette.muted)
                        .contentTransition(.symbolEffect(.replace))
                }
                .padding(16).contentShape(Rectangle())
                .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("photoCountry_\(hint.id)")
            .sensoryFeedback(.selection, trigger: selected)
            if selected && !hint.years.isEmpty {
                Divider().padding(.horizontal, 16)
                HStack {
                    Text("Visit year").font(.subheadline)
                    Spacer()
                    Menu {
                        Picker("Visit year", selection: Binding(get: { session.years[hint.id] },
                            set: { session.chooseYear($0, for: hint.id) })) {
                            Text("Unknown").tag(Int?.none)
                            ForEach(hint.years, id: \.self) { Text(String($0)).tag(Optional($0)) }
                        }
                    } label: {
                        HStack {
                            Text(session.years[hint.id].map(String.init) ?? "Unknown")
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }.accessibilityLabel("Visit year for \(country.name)")
                        .accessibilityValue(session.years[hint.id].map(String.init) ?? "Unknown")
                        .accessibilityIdentifier("photoYear_\(hint.id)")
                }.padding(.horizontal, 16)
            }
        }
        .background(selected ? Palette.pine.opacity(0.07) : Palette.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(selected ? Palette.pine : Palette.line,
                                                         lineWidth: selected ? 1.5 : 0.7))
    }

    private var confirmation: some View {
        VStack(spacing: 6) {
            if let error = session.errorMessage { Text(error).foregroundStyle(.red).font(.footnote) }
            Button {
                guard !social.deletionPending, session.confirm(travel) else { return }
                finish()
            } label: {
                Label(session.chosen.isEmpty ? "Add selected" : "Add selected (\(session.chosen.count))", systemImage: "lock.fill")
                    .font(.headline).foregroundStyle(session.chosen.isEmpty ? Palette.pine : .white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(session.chosen.isEmpty ? Palette.line : Palette.forest, in: Capsule())
            }.buttonStyle(.plain)
                .disabled(session.chosen.isEmpty).accessibilityIdentifier("addPhotoCountries")
        }.frame(maxWidth: 490).padding(.horizontal, 20).padding(.vertical, 10)
            .frame(maxWidth: .infinity).background(.regularMaterial)
    }

    private func finish() {
        session.close()
        completed()
        dismiss()
    }
}

/// Present the native limited picker from this sheet's own window on either display.
private struct PickerHost: UIViewRepresentable {
    let anchor: UIView
    func makeUIView(context: Context) -> UIView { anchor }
    func updateUIView(_ view: UIView, context: Context) {}
}
