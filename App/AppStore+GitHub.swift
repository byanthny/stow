import Foundation
import StowCore
import StowExtensionSDK
import StowExtensions
import StowGitHub
import StowSampleExtension

/// What only GitHub needs: finding `gh`, asking before using its login, and its settings. Its cards, pins, details
/// and refreshes go through the same code as every module's.
extension AppStore {
    /// GitHub, then the modules Stow is built with, in the order the board shows them.
    static let moduleIDs = [GitHubModuleID.module] + BuiltInModules.all.map(\.descriptor.id)

    /// Every module this app has. GitHub's draws its saved cards even without a client.
    func makeModules() -> ModuleHost {
        let github: [any StowModule] = [GitHubModule(client: githubClient)]
        return ModuleHost(modules: github + otherModules)
    }

    func configureGitHub() {
        let run = run(of: GitHubModuleID.module)
        sessionGeneration += 1
        cancelDetails()
        run.mismatch = nil
        githubClient = nil
        if base.githubEnabled, !isDemo, !isStopped {
            if let githubOverride {
                githubClient = githubOverride
            } else if let executable = foundGH {
                githubClient =
                    githubClientFactory?(executable) ?? GHClient(executableURL: executable, excluding: dataFolder)
            } else {
                run.isStale = true
                run.message =
                    "Stow can’t find the GitHub CLI (gh). Install it, or choose its location in Settings → Modules."
            }
        }
        restartModules()
    }

    private var foundGH: URL? {
        GHClient.discoverExecutable(preferredPath: base.ghExecutablePath, excluding: dataFolder)
    }

    /// True while GitHub is on and there is no `gh` to ask it with.
    var needsGitHubCLI: Bool {
        base.githubEnabled && !isDemo && run(of: GitHubModuleID.module).message != nil
            && !canAsk(GitHubModuleID.module)
    }

    func answerGitHubSetup(useGitHub: Bool) {
        offersGitHubSetup = false
        if useGitHub { setGitHubEnabled(true) }
    }

    func setGitHubEnabled(_ enabled: Bool) {
        offersGitHubSetup = false
        base.githubEnabled = enabled
        let run = run(of: GitHubModuleID.module)
        run.message = nil
        // Cards from before it was off may no longer be right.
        if !isDemo { run.isStale = true }
        configureGitHub()
        changed()
        onModuleWindowsChange?()
        if enabled { runOwned { await $0.refresh() } }
    }

    /// Settings → Modules → Keep pull requests you’ve reviewed. Turning it off drops those cards at once; the refresh
    /// it starts adds them when turned on.
    func setKeepsReviewedPullRequests(_ keeps: Bool) {
        guard keeps != base.keepsReviewedPullRequests else { return }
        base.keepsReviewedPullRequests = keeps
        follow(.configuration, in: GitHubModuleID.module)
        changed()
        runOwned { await $0.refresh() }
    }

    /// Settings → Modules → Keep merged and closed. A shorter time takes cards already past it off the board at once.
    func setTerminalCardKeepTime(_ keepTime: TerminalCardKeepTime) {
        guard keepTime != base.terminalCardKeepTime else { return }
        base.terminalCardKeepTime = keepTime
        follow(.configuration, in: GitHubModuleID.module)
        changed()
    }

    func setExecutablePath(_ path: String?) {
        base.ghExecutablePath = path
        configureGitHub()
        changed()
        runOwned { await $0.refresh() }
    }

    /// GitHub can't be asked anything without `gh`.
    func canAsk(_ moduleID: String) -> Bool { moduleID != GitHubModuleID.module || githubClient != nil }

    func refresh() async {
        // `gh` may have been installed since.
        if needsGitHubCLI, !isStopped, foundGH != nil { configureGitHub() }
        guard isLoaded, !isRestoringBackup, !isPaused, !isStopped, base.githubEnabled, !isDemo,
            canAsk(GitHubModuleID.module)
        else { return }
        await refreshModule(GitHubModuleID.module)
    }

    /// Refreshes as Stow comes forward, leaving out a module whose last refresh began within a minute and didn't fail.
    func refreshOnActivation() async {
        if !wasAsked(GitHubModuleID.module, within: 60) { await refresh() }
        await refreshModules(.activation)
    }

    func pin(_ reference: PullRequestReference) { pin(reference.modulePin, in: GitHubModuleID.module) }
}
