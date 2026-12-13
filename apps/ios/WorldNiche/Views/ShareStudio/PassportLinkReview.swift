import SwiftUI
import LinkPresentation

struct PassportLinkReview: View {
    let choices: [Country]
    let design: PassportDesign
    let palette: StudioPalette
    let format: StudioFormat
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var managing = false
    @State private var working = false
    @State private var error: String?
    @State private var created: VerifiedPassport?
    @State private var reviewing = false
    @Environment(\.scenePhase) private var phase
    @State private var recheck = false

    private var snapshot: PassportSnapshot {
        PassportSnapshot(countries: selected.sorted(), design: design, palette: palette, format: format)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let created {
                    ready(created)
                } else if reviewing {
                    review
                } else {
                    choose
                }
            }
            .navigationTitle(created != nil ? "Your link" : reviewing ? "Review link" : "Choose countries")
            .navigationBarTitleDisplayMode(.inline)
            .background(Palette.paper)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if reviewing && created == nil {
                        Button("Back", systemImage: "chevron.left") { reviewing = false; error = nil }
                            .disabled(working)
                    } else {
                        Button("Close") { dismiss() }.accessibilityIdentifier("closeLink")
                    }
                }
                if created == nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Manage") { managing = true }.disabled(working).accessibilityIdentifier("manageLinks")
                    }
                }
            }
            .onChange(of: social.activeOwner) { dismiss() }
            .onChange(of: choices) {
                guard created == nil, !working else { return }
                selected.formIntersection(choices.map(\.id))
                reviewing = false
            }
            .sheet(isPresented: $managing) { PassportLinkManager() }
            .interactiveDismissDisabled(working)
            .tint(Palette.pine)
        }
    }

    private var choose: some View {
        List {
            Section {
                if choices.isEmpty {
                    Text("Sync your visits to share a link. You can still share a card as an image.")
                }
                ForEach(choices) { country in
                    let included = selected.contains(country.id)
                    Button {
                        if included { selected.remove(country.id) } else { selected.insert(country.id) }
                    } label: {
                        HStack {
                            Text(country.flag).accessibilityHidden(true)
                            Text(country.name)
                            Spacer()
                            Image(systemName: included ? "checkmark.circle.fill" : "circle")
                        }.contentShape(Rectangle())
                    }
                    .disabled(!included && selected.count >= 12)
                    .accessibilityIdentifier("link_\(country.id)")
                    .accessibilityAddTraits(included ? .isSelected : [])
                }
            } header: {
                Text("Choose up to 12 synced countries. Anyone with the link and services that preview it can see them.")
                    .font(.subheadline).textCase(nil).foregroundStyle(Palette.pine).padding(.bottom, 10)
            } footer: {
                Text("Creating a link is separate from sharing with friends. It won’t change your friend settings.")
            }
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Button { reviewing = true } label: {
                Text("Review link (\(selected.count) of 12)").frame(maxWidth: .infinity)
            }.disabled(selected.isEmpty).buttonStyle(.borderedProminent).controlSize(.large)
                .tint(Palette.forest).padding().background(.regularMaterial).accessibilityIdentifier("reviewSelection")
        }
    }

    private var review: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let card = snapshot.print {
                    Image(uiImage: card.image(scale: 2)).resizable().scaledToFit()
                        .frame(maxWidth: 280, maxHeight: 310).clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel(card.description).accessibilityIdentifier("linkProof")
                    Text(card.countries.map(\.name).joined(separator: ", ")).font(.headline)
                }
                Text("Anyone with this link can see these countries and this design for 7 days. That includes people you’ve blocked and services that preview links.")
                Text("No name, dates, visit history, photos or notes. You can revoke the link in Manage. Copies and cached previews may remain.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                if let error { Text(error).foregroundStyle(Palette.clay).accessibilityIdentifier("linkError") }
                Button { Task { await publish() } } label: {
                    Text(working ? "Preparing…" : "Create 7-day link").frame(maxWidth: .infinity)
                }.disabled(working).buttonStyle(.borderedProminent).controlSize(.large)
                    .tint(Palette.forest).accessibilityIdentifier("publishLink")
            }.padding(20).frame(maxWidth: 480).frame(maxWidth: .infinity).multilineTextAlignment(.center)
        }
    }

    private func ready(_ link: VerifiedPassport) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("Link preview").font(.title2.bold())
                if recheck {
                    ProgressView("Checking link…")
                } else {
                    PassportRichPreview(metadata: link.metadata)
                        .frame(maxWidth: 420).aspectRatio(1.43, contentMode: .fit)
                        .accessibilityIdentifier("richPassport")
                }
                if let expiration = link.record.expiration {
                    Text("Expires \(expiration.formatted(date: .abbreviated, time: .shortened))")
                }
                Text("Anyone with the link can open it. Messages may display a different crop or keep a saved preview.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                ShareImageActions(title: link.metadata.title ?? "Passport", image: link.image,
                                  identifier: "sharePassportURL", url: link.url)
                    .disabled(working || recheck)
                Button("Revoke link", role: .destructive) {
                    working = true
                    Task {
                        defer { working = false }
                        do {
                            guard let api = social.api, let owner = social.activeOwner else { throw SocialError.signInRequired }
                            try await api.revokePassport(owner: owner, id: link.record.id)
                            dismiss()
                        } catch {
                            created = nil
                            self.error = "Couldn’t confirm revocation. Check Manage when you’re connected."
                        }
                    }
                }.disabled(working).accessibilityIdentifier("revokeCreated")
                if let error { Text(error).foregroundStyle(Palette.clay) }
            }.padding(20).frame(maxWidth: 490).frame(maxWidth: .infinity).multilineTextAlignment(.center)
        }
        .onChange(of: phase) { if phase == .background { recheck = true } }
        .task(id: phase) {
            guard phase == .active, !working, let expiry = link.record.expiration else { return }
            if recheck {
                do {
                    let current = try await VerifiedPassport.load(link.record, expected: snapshot)
                    guard !Task.isCancelled, !working else { return }
                    created = current
                    recheck = false
                } catch {
                    guard !Task.isCancelled, !working else { return }
                    created = nil
                    self.error = "This link may have expired or been revoked. Check Manage when you’re connected."
                    return
                }
            }
            do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) }
            catch { return }
            guard !working else { return }
            created = nil
            error = "This link has expired."
        }
    }

    private func publish() async {
        guard !working else { return }
        guard let api = social.api, let owner = social.activeOwner, selected.isSubset(of: choices.map(\.id)) else {
            error = "Sign in and sync your visits to create a link."
            return
        }
        let request = snapshot
        working = true
        error = nil
        defer { working = false }
        do {
            let record = try await api.createPassport(owner: owner, snapshot: request)
            do {
                let link = try await VerifiedPassport.load(record, expected: request)
                guard social.activeOwner == owner, !Task.isCancelled else { throw CancellationError() }
                recheck = phase == .background
                created = link
            } catch {
                try await api.revokePassport(owner: owner, id: record.id)
                self.error = "The preview didn’t load. This link was closed. You can still share an image."
            }
        } catch SocialError.rateLimited {
            error = "Link limit reached. Revoke an older link or try again tomorrow."
        } catch {
            self.error = "Couldn’t confirm a link. Check Manage for active links and sync your visits before retrying. You can still share an image."
        }
    }
}

private struct PassportRichPreview: UIViewRepresentable {
    let metadata: LPLinkMetadata
    func makeUIView(context: Context) -> LPLinkView { LPLinkView(metadata: metadata) }
    func updateUIView(_ view: LPLinkView, context: Context) {}
}

struct PassportLinkManager: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var records: [PassportLinkRecord]?
    @State private var failed = false
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                if failed {
                    Text("Couldn’t confirm active links. Check your connection.")
                    Button("Try again") { Task { await refresh() } }
                } else if let records {
                    if records.isEmpty { Text("No active links") }
                    ForEach(records) { record in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(record.design.title) · \(record.palette.label) · \(record.format.label)").font(.headline)
                            Text(record.countries.compactMap { CountryRepository.country(id: $0)?.name }.joined(separator: ", "))
                            if let expiration = record.expiration {
                                Text("Expires \(expiration.formatted(date: .abbreviated, time: .shortened))").font(.footnote)
                            }
                            Button("Revoke link", role: .destructive) {
                                Task { await refresh(revoking: record.id) }
                            }.disabled(busy).accessibilityIdentifier("revokeLink")
                        }.padding(.vertical, 6)
                    }
                } else { ProgressView() }
                Text("Revoking stops new views. Copies and cached previews may remain.").font(.footnote)
            }
            .navigationTitle("Passport links").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
            .task { await refresh() }
        }
    }

    private func refresh(revoking id: UUID? = nil) async {
        guard !busy else { return }
        guard let api = social.api, let owner = social.activeOwner else { failed = true; return }
        busy = true
        failed = false
        defer { busy = false }
        do {
            if let id { try await api.revokePassport(owner: owner, id: id) }
            let response = try await api.passportLinks(owner: owner)
            guard social.activeOwner == owner else { return }
            records = response
        } catch { failed = true }
    }
}
