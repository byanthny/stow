import StowCore
import StowExtensionSDK

@testable import Stow

/// GitHub's part of the store by pull request, as the tests name it.
extension AppStore {
    var github: ModuleRun { run(of: GitHubModuleID.module) }
    var accountMismatch: String? { github.mismatch?.account }

    func cards(in section: BoardLayout.Section) -> [BoardCard] { self.section(section)?.cards ?? [] }

    func toggleDetails(_ reference: PullRequestReference) { toggleDetails(reference.item) }

    func togglePin(_ reference: PullRequestReference) {
        guard let card = cards(of: GitHubModuleID.module).first(where: { $0.id == reference.item }) else { return }
        togglePin(card)
    }

    func dismiss(_ reference: PullRequestReference) { dismiss(reference.item) }

    func badge(for reference: PullRequestReference) -> BadgeSummary? {
        cards(of: GitHubModuleID.module).first { $0.id == reference.item }.flatMap(badge(for:))
    }
}

extension PullRequestReference {
    var item: ModuleItemKey { ModuleItemKey(moduleID: GitHubModuleID.module, itemID: id) }
}

extension BoardCard {
    /// The pull request's number.
    var number: Int? { PullRequestReference(pin: pin)?.number }
}
