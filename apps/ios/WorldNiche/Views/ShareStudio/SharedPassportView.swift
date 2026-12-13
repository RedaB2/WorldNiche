import SwiftUI

/// A capability opens only a read-only print. It never starts a session, logs a
/// visit, resolves a friend profile or changes an invitation.
struct SharedPassportView: View {
    let route: PassportRoute
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var card: PassportPrint?
    @State private var missing = false
    @State private var offline = false
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            Group {
                if let card, phase == .active {
                    ScrollView {
                        VStack(spacing: 18) {
                            Image(uiImage: card.image()).resizable().scaledToFit()
                                .frame(maxWidth: 440).clipShape(RoundedRectangle(cornerRadius: 18))
                                .accessibilityLabel(card.summary)
                            Text(card.countries.map(\.name).joined(separator: " · "))
                                .multilineTextAlignment(.center).font(.title3)
                            Text("Anyone with this link can view the selection until it’s revoked or expires.")
                                .foregroundStyle(Palette.muted).font(.subheadline).multilineTextAlignment(.center)
                        }.padding().frame(maxWidth: 520).frame(maxWidth: .infinity)
                    }
                } else if offline || missing {
                    ContentUnavailableView {
                        Label(offline ? "Can’t load Passport" : "Passport unavailable", systemImage: "link")
                    } description: {
                        Text(offline ? "Check your connection and try again." : "This link may have expired or been revoked. Ask the sender for a new link.")
                    } actions: {
                        if offline { Button("Try again") { retry += 1 } }
                    }
                } else { ProgressView("Opening Passport…") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Palette.pine).background(Palette.paper)
            .navigationTitle("Shared Passport").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task(id: phase == .active ? retry : -1) {
                card = nil
                guard phase == .active else { return }
                missing = false
                offline = false
                guard let token = route.token else { missing = true; return }
                do {
                    let snapshot = try await PassportEndpoint.read(token)
                    if !Task.isCancelled { card = snapshot.print }
                } catch URLError.fileDoesNotExist { if !Task.isCancelled { missing = true } }
                catch { if !Task.isCancelled { offline = true } }
            }
        }
    }
}
