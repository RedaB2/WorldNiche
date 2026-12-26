import SwiftUI

extension PostVisitReminders {
    /// A background relaunch can happen without an active SwiftUI scene.
    /// Resolve the local session only. Don't unlock a journal or start a pull.
    func restoreLocalWorkspace(_ social: SocialStore) async {
        guard enabled, !social.deletionPending else { return }
        let travel = social.travel
        let workspace = travel.workspaceID
        guard let owner = await social.api?.currentUserID() else { return }
        guard enabled, workspace == travel.workspaceID, !social.deletionPending,
              UIApplication.shared.isProtectedDataAvailable,
              let logged = travel.reminderEntries(owner: owner) else { return }
        configure(owner: owner, workspaceID: workspace, logged: logged)
    }
}

struct PostVisitLifecycle: ViewModifier {
    let social: SocialStore
    @Environment(DiscoveryJournal.self) private var journal
    @EnvironmentObject private var factCatalog: HistoricalFactCatalog
    @Environment(\.scenePhase) private var phase
    @Environment(\.isEnabled) private var canPresent
    @State private var anchor = UIView()
    @State private var reminderSheet: UIViewController?
    private let reminders = PostVisitReminders.shared

    private struct Workspace: Equatable {
        let id: UUID
        let owner: UUID?
        let ready: Bool
        let deleting: Bool
        let logged: [String: Date]
    }

    private var workspace: Workspace {
        let travel = social.travel
        return Workspace(id: travel.workspaceID, owner: travel.owner, ready: travel.canAddSelectedCountries && social.activeOwner != nil && social.activeOwner == travel.owner,
                         deleting: social.deletionPending, logged: TravelVisit.latestEntryTimes(travel.visits))
    }

    func body(content: Content) -> some View {
        content
            .background(PostVisitWindow(anchor: anchor).frame(width: 1, height: 1).allowsHitTesting(false))
            .onChange(of: workspace, initial: true) { old, current in
                if current.deleting || (old.owner != current.owner && old.ready) {
                    reminders.reset()
                }
                if current.ready && !current.deleting {
                    reminders.configure(owner: current.owner, workspaceID: current.id, logged: current.logged)
                } else if old.ready && old.id != current.id {
                    reminders.reset()
                }
            }
            .onDisappear {
                reminderSheet?.dismiss(animated: false)
                reminderSheet = nil
            }
            .onChange(of: phase, initial: true) { _, phase in reminders.setActive(phase == .active) }
            .task(id: canPresent && phase == .active && workspace.ready && !workspace.deleting ? reminders.route : nil) {
                guard canPresent, phase == .active, workspace.ready, !workspace.deleting,
                      let stop = reminders.route, let country = CountryRepository.country(id: stop.countryID) else { return }
                await present(country, stop: stop, in: workspace.id)
            }
    }

    /// Present above any existing sheet so opening a reminder never discards
    /// another edit. Wait for the window and its transition on cold launch.
    private func present(_ country: Country, stop: PostVisitQueue.Stop, in workspaceID: UUID) async {
        while !Task.isCancelled, reminders.route == stop, workspaceID == workspace.id {
            let recent = workspace.logged[country.id]
            let added = recent != reminders.earlierReminderEntry(countryID: country.id)
                && (recent ?? .distantPast) >= stop.since
            if added || !reminders.shouldPresent(stop.notificationID) {
                reminders.consumeRoute()
                return
            }
            if var presenter = anchor.window?.rootViewController {
                while let top = presenter.presentedViewController { presenter = top }
                if presenter.viewIfLoaded?.window != nil, presenter.transitionCoordinator == nil,
                   !presenter.isBeingDismissed, !(presenter is UIAlertController) {
                    // The new hosting controller starts a separate environment, including for the country picker.
                    let editor = VisitEditor(country: country, reminderSince: stop.since)
                        .environment(social)
                        .environment(journal)
                        .environmentObject(factCatalog)
                        .tint(Palette.pine)
                    let sheet = UIHostingController(rootView: editor)
                    sheet.modalPresentationStyle = .pageSheet
                    reminderSheet = sheet
                    presenter.present(sheet, animated: true)
                    reminders.consumeRoute()
                    return
                }
            }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        }
    }
}

private struct PostVisitWindow: UIViewRepresentable {
    let anchor: UIView
    func makeUIView(context: Context) -> UIView { anchor }
    func updateUIView(_ view: UIView, context: Context) {}
}
