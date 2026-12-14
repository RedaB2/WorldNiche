import SwiftUI

struct CountryReviewsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let country: Country
    var preferredVisitID: UUID? = nil
    var selectedRating: Int? = nil

    var body: some View {
        NavigationStack {
            Group {
                if let api = social.api, let owner = social.activeOwner, social.travel.owner == owner {
                    CountryReviews(country: country, preferredVisitID: preferredVisitID,
                                   selectedRating: selectedRating, owner: owner, api: api)
                        .id(social.travel.workspaceID)
                } else {
                    ContentUnavailableView("Reviews unavailable", systemImage: "star.bubble",
                                           description: Text("Check your connection and try again."))
                }
            }
            .background(Palette.paper)
            .navigationTitle("Traveler reviews").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Close") { dismiss() } } }
        }
    }
}

private struct CountryReviews: View {
    @Environment(SocialStore.self) private var social
    let country: Country
    let preferredVisitID: UUID?
    let selectedRating: Int?
    let owner: UUID
    let api: SocialAPI

    @State private var feed: ReviewFeed?
    @State private var working = false
    @State private var error: String?
    @State private var message: String?
    @State private var composing: ReviewDraft?
    @State private var handledStar = false
    @State private var deleting = false
    @State private var blocking: CountryReview?
    @State private var reporting: CountryReview?

    private var visits: [TravelVisit] { social.travel.visits.filter { $0.countryId == country.id } }
    private var startingVisit: UUID? {
        if let mine = feed?.mine { return mine.visitId }
        if let preferredVisitID { return visits.first { $0.id == preferredVisitID }?.id }
        return visits.first?.id
    }
    private var restricted: Bool { social.profile?.communityRestricted == true }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Text("\(country.flag)  \(country.name)").scaledFont(size: 32, design: .serif)
                    .accessibilityAddTraits(.isHeader)
                if let message { Text(message).font(.callout) }
                if let error {
                    Text(error).foregroundStyle(Palette.clay)
                    Text("Pull down to refresh reviews.").font(.footnote).foregroundStyle(Palette.muted)
                }
                if working { ProgressView("Updating reviews") }
                if let feed {
                    if restricted {
                        Text("Sharing is paused. Contact support in Settings.")
                    } else {
                        summary(feed)
                    }
                    if let mine = feed.mine {
                        card(mine, own: true)
                    } else if !restricted {
                        if startingVisit == nil {
                            Label("Log a visit in your journal to write a review.", systemImage: "book.closed")
                                .font(.callout)
                        } else {
                            Button.haptic("Write a review", systemImage: "square.and.pencil") { editReview() }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .tint(Palette.forest).foregroundStyle(.white).accessibilityIdentifier("writeReview")
                        }
                    }
                    if !restricted && !feed.reviews.isEmpty {
                        Eyebrow(text: "Most recent")
                        ForEach(feed.reviews) { card($0, own: false) }
                    }
                }
                Link("Community guidelines", destination: social.communityURL).font(.footnote)
            }
            .padding(22).frame(maxWidth: 600).frame(maxWidth: .infinity)
            .foregroundStyle(Palette.pine)
        }
        .disabled(working)
        .task { await reload() }
        .refreshable { await reload() }
        .refreshLiveContent { Task { await reload() } }
        .sheet(item: $composing) { draft in
            ReviewComposer(country: country, owner: owner, api: api, draft: draft) {
                composing = nil
                Task { await reload(after: "Review submitted.") }
            }
        }
        .sheet(item: $reporting) { review in
            ReviewReportView { report, block in
                reporting = nil
                Task { await perform(.report(report, block: block), review: review) }
            }
        }
        .confirmationDialog("Delete your review?", isPresented: $deleting, titleVisibility: .visible) {
            Button.haptic("Delete review", role: .destructive) {
                if let mine = feed?.mine { Task { await perform(.delete, review: mine) } }
            }
        } message: { Text("Your private visit stays in your journal.") }
        .confirmationDialog("Block this traveler?", isPresented: Binding(
            get: { blocking != nil }, set: { if !$0 { blocking = nil } }
        ), titleVisibility: .visible, presenting: blocking) { review in
            Button.haptic("Block traveler", role: .destructive) { Task { await perform(.block, review: review) } }
        } message: { _ in Text("You’ll no longer see one another’s reviews. This also removes any friendship.") }
    }

    private func summary(_ feed: ReviewFeed) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let rating = feed.rating {
                Label("\(rating.formatted(.number.precision(.fractionLength(1)))) / 5   ·   \(feed.count) \(feed.count == 1 ? "review" : "reviews")",
                      systemImage: "star.fill")
                    .font(.headline)
                Text("Visits and costs are self-reported.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            } else {
                Text("Be the first to review \(country.name).").font(.headline)
            }
        }
    }

    private func card(_ review: CountryReview, own: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(own ? "Your review" : review.trip.rawValue.capitalized,
                      systemImage: own ? "person.crop.circle" : "suitcase")
                    .font(.subheadline.bold())
                Spacer()
                if !own {
                    Menu {
                        Button("Report review", systemImage: "flag") { reporting = review }
                        Button("Block traveler", systemImage: "hand.raised", role: .destructive) { blocking = review }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Review options").accessibilityIdentifier("reviewOptions")
                }
            }
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { star in
                    Image(systemName: review.rating >= star ? "star.fill" : "star")
                }
            }
            .foregroundStyle(Palette.clay).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(review.rating) of 5 stars")
            Text(context(review, own: own)).font(.callout).bold()
            if let tip = review.tip { Text(verbatim: tip).fixedSize(horizontal: false, vertical: true) }
            Text("Posted \(Date(timeIntervalSince1970: review.publishedAt).formatted(date: .abbreviated, time: .omitted))")
                .font(.footnote).foregroundStyle(Palette.muted)
            if own {
                if review.hidden == true {
                    Text("Only you can see this review during moderation.").font(.footnote)
                } else if review.tipStatus == "pending" {
                    Text("Your rating is public. Your tip is waiting for human review.").font(.footnote)
                } else if review.tipStatus == "rejected" {
                    Text("Your tip wasn’t published. Edit it to follow the community guidelines.").font(.footnote)
                }
                HStack {
                    if !restricted && review.hidden != true && visits.contains(where: { $0.id == review.visitId }) {
                        Button.haptic("Edit") { editReview() }.accessibilityIdentifier("editReview")
                    }
                    Button.haptic("Delete", role: .destructive) { deleting = true }
                        .accessibilityIdentifier("deleteReview")
                }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).editorialCard()
    }

    private func context(_ review: CountryReview, own: Bool) -> String {
        var fields = [review.highlight.rawValue.capitalized]
        if own { fields.append(review.trip.rawValue.capitalized) }
        if let year = review.travelYear { fields.append("Visited \(year)") }
        if let cost = review.budget, (1...3).contains(cost) { fields.append(String(repeating: "$", count: cost)) }
        return fields.joined(separator: "  ·  ")
    }

    private func editReview(stars: Int? = nil) {
        let visit = stars == nil ? startingVisit : preferredVisitID
        guard !restricted, let feed, feed.mine?.hidden != true,
              let visit, visits.contains(where: { $0.id == visit }) else { return }
        if let mine = feed.mine, !visits.contains(where: { $0.id == mine.visitId }) { return }
        composing = ReviewDraft(visit: visit, editing: feed.mine, selectedRating: stars)
    }

    private func reload(after confirmation: String? = nil) async {
        guard !working, composing == nil || confirmation != nil, social.activeOwner == owner else { return }
        let workspace = social.travel.workspaceID
        working = true
        defer { working = false }
        message = confirmation
        error = nil
        do {
            let result = try await api.reviews(owner: owner, country: country.id)
            guard !Task.isCancelled, social.activeOwner == owner, social.travel.workspaceID == workspace else { return }
            feed = result
            let visible = result.mine?.hidden == true ? nil : result.mine
            social.travel.updatePublicStars(for: country.id, visit: visible?.visitId, stars: visible?.rating, workspace: workspace)
            if !handledStar, let selectedRating {
                handledStar = true
                editReview(stars: selectedRating)
            }
        } catch is CancellationError {
        } catch {
            feed = nil
            self.error = "Couldn’t refresh reviews. Check your connection and try again."
        }
    }

    private func perform(_ action: ReviewAction, review: CountryReview) async {
        guard !working, social.activeOwner == owner else { return }
        let workspace = social.travel.workspaceID
        working = true
        message = nil
        do {
            try await api.reviewAction(action, owner: owner, revision: review.id)
            guard social.activeOwner == owner, social.travel.workspaceID == workspace else { return }
            let confirmation: String
            switch action {
            case .delete:
                social.travel.updatePublicStars(for: country.id, visit: nil, stars: nil, workspace: workspace)
                confirmation = "Review deleted."
            case .block: confirmation = "Traveler blocked."
            case .report(_, let block): confirmation = block ? "Reported and blocked." : "Reported and hidden."
            }
            if action.blocksTraveler { await social.refreshVisibleProfiles(force: true) }
            working = false
            await reload(after: confirmation)
        } catch {
            working = false
            self.error = "Couldn’t confirm this change."
        }
    }
}

private struct ReviewReportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reason: ReviewReport?
    @State private var block = false
    let submit: (ReviewReport, Bool) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Picker("Reason", selection: $reason) {
                    Text("Choose a reason").tag(ReviewReport?.none)
                    ForEach(ReviewReport.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                }.pickerStyle(.inline)
                Section {
                    Toggle("Also block this traveler", isOn: $block)
                } footer: {
                    Text("Reporting hides the review for you and sends it to moderators. Blocking also removes any friendship.")
                }
                Button.haptic("Send report") { if let reason { submit(reason, block) } }.disabled(reason == nil)
            }
            .navigationTitle("Report review").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Cancel") { dismiss() } } }
        }
    }
}

private struct ReviewComposer: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let country: Country
    let owner: UUID
    let api: SocialAPI
    @State var draft: ReviewDraft
    let published: () -> Void
    @State private var working = false
    @State private var error: String?
    private var visits: [TravelVisit] { social.travel.visits.filter { $0.countryId == country.id } }
    private var selected: TravelVisit? { visits.first { $0.id == draft.visit } }
    private var visitSynced: Bool { selected.map { social.travel.isSynced($0) } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Your visit", selection: $draft.visit) {
                        ForEach(Array(visits.enumerated()), id: \.element.id) { index, visit in
                            Text(visitLabel(visit, number: visits.count - index)).tag(visit.id)
                        }
                    }
                    .onChange(of: draft.visit) { draft.year = nil }
                    if !visitSynced {
                        if social.travel.isSyncing {
                            ProgressView("Syncing visit")
                        } else {
                            Button.haptic("Sync visit to publish") { Task { await social.travel.synchronize() } }
                        }
                    }
                } header: {
                    Text(country.name)
                } footer: {
                    if draft.previous != nil {
                        Text("Publishing changes replaces your current review for this country.").bold()
                    }
                    Text("Publishing shares the details below with other travelers, even with friend sharing off. Your name, photo and Journal stay private.")
                }
                Section("Your public review") {
                    stars
                    Picker("Trip", selection: $draft.trip) {
                        Text("Choose").tag(ReviewTrip?.none)
                        ForEach(ReviewTrip.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                    }.accessibilityIdentifier("reviewTrip")
                    Picker("Highlight", selection: $draft.highlight) {
                        Text("Choose").tag(ReviewHighlight?.none)
                        ForEach(ReviewHighlight.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                    }.accessibilityIdentifier("reviewHighlight")
                    Picker("Cost", selection: $draft.budget) {
                        Text("Skip").tag(Int?.none)
                        Text("$ · Affordable").tag(Optional(1))
                        Text("$$ · Moderate").tag(Optional(2))
                        Text("$$$ · Pricey").tag(Optional(3))
                    }
                    if let year = selected?.year {
                        Toggle("Share visit year (\(String(year)))", isOn: Binding(
                            get: { draft.year == year }, set: { draft.year = $0 ? year : nil }
                        ))
                    }
                }
                Section {
                    TextField("What should another traveler know?", text: $draft.tip, axis: .vertical)
                        .lineLimit(2...6).accessibilityIdentifier("reviewTip")
                    if !draft.validTip {
                        Text("Use up to 500 characters and leave out links and hidden characters.").foregroundStyle(.red)
                    }
                } header: { Text("Tip • Optional") } footer: {
                    Text("Our team reviews tips before publication. Leave out private details.")
                }
                Section {
                    Link("Community guidelines", destination: social.communityURL).font(.footnote)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button.haptic {
                    Task { await publish() }
                } label: {
                    if working { ProgressView().tint(.white) } else {
                        Text(draft.previous == nil ? "Publish review" : "Publish changes")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .tint(Palette.forest).foregroundStyle(.white)
                .disabled(!draft.ready || !visitSynced).accessibilityIdentifier("publishReview")
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
            }
            .scrollContentBackground(.hidden).background(Palette.paper)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(draft.previous == nil ? "Write a review" : "Edit review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Cancel") { dismiss() } } }
            .disabled(working)
            .interactiveDismissDisabled(working)
            .alert("Check your review", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .onChange(of: selected?.year, initial: true) { if draft.year != selected?.year { draft.year = nil } }
        }
    }

    private var stars: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { value in
                Button.haptic {
                    draft.rating = value
                } label: {
                    Image(systemName: draft.rating >= value ? "star.fill" : "star")
                        .font(.title2).foregroundStyle(Palette.clay)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(value) of 5 stars")
                .accessibilityAddTraits(draft.rating == value ? .isSelected : [])
                .accessibilityIdentifier("reviewStars\(value)")
            }
        }
    }

    private func visitLabel(_ visit: TravelVisit, number: Int) -> String {
        var fields = ["Visit \(number)"]
        fields.append(visit.travelDate)
        if !visit.city.isEmpty { fields.append(visit.city) }
        return fields.joined(separator: " · ")
    }

    private func publish() async {
        guard !working, visitSynced, social.activeOwner == owner, social.travel.owner == owner,
              social.profile?.communityRestricted != true else { return }
        let workspace = social.travel.workspaceID
        working = true
        defer { working = false }
        do {
            try await api.publishReview(owner: owner, country: country.id, draft: draft)
            guard social.activeOwner == owner, social.travel.workspaceID == workspace else { return }
            social.travel.updatePublicStars(for: country.id, visit: draft.visit, stars: draft.rating, workspace: workspace)
            published()
        } catch SocialError.rateLimited {
            self.error = "You’ve reached the review limit. Try again later."
        } catch {
            self.error = "Couldn’t confirm publication. Make sure the visit has synced and refresh reviews before retrying."
        }
    }
}
