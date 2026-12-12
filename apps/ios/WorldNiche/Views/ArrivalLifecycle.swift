import SwiftUI

extension ArrivalReminders {
    /// A background relaunch can happen without an active SwiftUI scene.
    /// Resolve the local session only. Don't unlock a journal or start a pull.
    func restoreLocalWorkspace(_ social: SocialStore) async {
        guard enabled, !social.deletionPending else { return }
        let travel = social.travel
        let workspace = travel.workspaceID
        let owner = await social.api?.currentUserID()
        guard enabled, workspace == travel.workspaceID, !social.deletionPending,
              UIApplication.shared.isProtectedDataAvailable,
              let visited = travel.arrivalCountries(owner: owner) else { return }
        configure(owner: owner, workspaceID: workspace, visited: visited)
    }
}

struct ArrivalLifecycle: ViewModifier {
    let social: SocialStore
    @Environment(\.scenePhase) private var phase
    @State private var anchor = UIView()
    private let reminders = ArrivalReminders.shared

    private struct Workspace: Equatable {
        let id: UUID
        let owner: UUID?
        let ready: Bool
        let deleting: Bool
        let visited: Set<String>
    }

    private var workspace: Workspace {
        let travel = social.travel
        return Workspace(id: travel.workspaceID, owner: travel.owner, ready: travel.canAddSelectedCountries,
                         deleting: social.deletionPending, visited: Set(travel.visits.map(\.countryId)))
    }

    func body(content: Content) -> some View {
        content
            .background(ArrivalWindow(anchor: anchor).frame(width: 1, height: 1).allowsHitTesting(false))
            .onChange(of: workspace, initial: true) { old, current in
                if current.deleting || (old.owner != current.owner && old.ready) {
                    reminders.reset()
                }
                if current.ready && !current.deleting {
                    reminders.configure(owner: current.owner, workspaceID: current.id, visited: current.visited)
                } else if old.ready && old.id != current.id {
                    reminders.reset()
                }
            }
            .onChange(of: phase, initial: true) { _, phase in reminders.setActive(phase == .active) }
            .task(id: phase == .active && workspace.ready && !workspace.deleting ? reminders.route : nil) {
                guard phase == .active, workspace.ready, !workspace.deleting,
                      let code = reminders.route, let country = CountryRepository.country(id: code) else { return }
                await present(country, in: workspace.id)
            }
    }

    /// Present above any existing sheet so opening a reminder never discards
    /// another edit. Wait for the window and its transition on cold launch.
    private func present(_ country: Country, in workspaceID: UUID) async {
        while !Task.isCancelled, reminders.route == country.id, workspaceID == workspace.id {
            if workspace.visited.contains(country.id) { reminders.consumeRoute(); return }
            if var presenter = anchor.window?.rootViewController {
                while let top = presenter.presentedViewController { presenter = top }
                if presenter.viewIfLoaded?.window != nil, presenter.transitionCoordinator == nil,
                   !presenter.isBeingDismissed, !(presenter is UIAlertController) {
                    let editor = VisitEditor(country: country, arrival: true)
                        .environment(social).tint(Palette.pine)
                    let sheet = UIHostingController(rootView: editor)
                    sheet.modalPresentationStyle = .pageSheet
                    presenter.present(sheet, animated: true)
                    reminders.consumeRoute()
                    return
                }
            }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        }
    }
}

private struct ArrivalWindow: UIViewRepresentable {
    let anchor: UIView
    func makeUIView(context: Context) -> UIView { anchor }
    func updateUIView(_ view: UIView, context: Context) {}
}
