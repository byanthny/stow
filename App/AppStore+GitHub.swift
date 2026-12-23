import Foundation
import StowCore
import StowExtensions
import StowGitHub
import StowSampleExtension

/// What only GitHub needs: finding `gh`, asking before using its login, and its settings. Its cards, pins, details
/// and refreshes go through the same code as every module's.
extension AppStore {
    static let moduleIDs = [GitHubModuleID.module, SyntheticModule.id]

    /// Every module this app has. GitHub's draws its saved cards even without a client.
    func makeModules() -> ModuleHost { ModuleHost(modules: [GitHubModule(client: githubClient), SyntheticModule()]) }

    func configureGitHub() {
        let run = run(of: GitHubModuleID.module)
        sessionGeneration += 1
        cancelDetails()
        run.mismatch = nil
        githubClient = nil
        if base.githubEnabled, !isDemo, !isStopped {
            if let githubOverride {
                githubClient = githubOverride
            } else if let executable = GHClient.discoverExecutable(
                preferredPath: base.ghExecutablePath, excluding: dataFolder)
            {
                githubClient =
                    githubClientFactory?(executable) ?? GHClient(executableURL: executable, excluding: dataFolder)
            } else {
                run.isStale = true
                run.message = "GitHub is unavailable. Install gh or choose its executable in Settings."
            }
        }
        restartModules()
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
        if enabled { runOwned { await $0.refresh() } }
    }

    /// Settings → GitHub → Keep pull requests you’ve reviewed. Turning it off drops those cards at once; the refresh
    /// it starts adds them when turned on.
    func setKeepsReviewedPullRequests(_ keeps: Bool) {
        guard keeps != base.keepsReviewedPullRequests else { return }
        base.keepsReviewedPullRequests = keeps
        follow(.configuration, in: GitHubModuleID.module)
        changed()
        runOwned { await $0.refresh() }
    }

    /// Settings → Board → Keep merged and closed. A shorter time takes cards already past it off the board at once.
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

    var isRefreshing: Bool { run(of: GitHubModuleID.module).isRefreshing }

    /// GitHub can't be asked anything without `gh`.
    func canAsk(_ moduleID: String) -> Bool { moduleID != GitHubModuleID.module || githubClient != nil }

    func refresh() async {
        guard isLoaded, !isRestoringBackup, !isPaused, !isStopped, base.githubEnabled, !isDemo,
            canAsk(GitHubModuleID.module)
        else { return }
        let attempt = now()
        lastRefreshAttempt = attempt
        // A refresh that failed lets the next activation try again, unless a later attempt has started since.
        if !(await refreshModule(GitHubModuleID.module)), lastRefreshAttempt == attempt { lastRefreshAttempt = nil }
    }

    /// Refreshes as Stow comes forward, unless a refresh that didn't fail asked GitHub within the last minute.
    func refreshOnActivation() async {
        if let lastRefreshAttempt, now() < lastRefreshAttempt + .seconds(60) { return }
        await refresh()
    }

    func pin(_ reference: PullRequestReference) { pin(reference.modulePin, in: GitHubModuleID.module) }
}
