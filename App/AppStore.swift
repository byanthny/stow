import AppKit
import Observation
import StowCore
import StowExtensionSDK
import StowExtensions
import StowGitHub
import StowSampleExtension

/// One note's observed values, so a view reading one note updates only when that note changes.
@MainActor @Observable
final class NoteModel: Identifiable {
    let id: UUID
    let createdAt: Date
    /// The note's text. Setting it notifies at once, without comparing the whole text a second time.
    var markdown: String {
        get {
            access(keyPath: \.markdown)
            return text
        }
        set { withMutation(keyPath: \.markdown) { text = newValue } }
    }
    @ObservationIgnored private var text: String
    var link: NoteLink?
    var isDetached: Bool
    var isAlwaysOnTop: Bool
    var color: NoteColor?
    /// Set for a secure note, whose text stays empty.
    var secure: SecureNote?
    var updatedAt: Date
    /// Nothing observes the frame, so moving the note's window redraws nothing.
    @ObservationIgnored var frame: WindowFrame?
    /// Set once the store drops this model, after which its views show nothing.
    private(set) var isRemoved = false

    init(_ note: Note) {
        id = note.id
        createdAt = note.createdAt
        // A secure note's file never holds its secret, so text found there isn't shown or kept.
        text = note.secure == nil ? note.markdown : ""
        link = note.link
        isDetached = note.isDetached
        isAlwaysOnTop = note.isAlwaysOnTop
        color = note.color
        secure = note.secure
        updatedAt = note.updatedAt
        frame = note.frame
    }

    /// The note as it is saved.
    var value: Note {
        Note(
            id: id, markdown: markdown, link: link, isDetached: isDetached, isAlwaysOnTop: isAlwaysOnTop,
            frame: frame, color: color, secure: secure, createdAt: createdAt, updatedAt: updatedAt)
    }

    /// The linked pull request. Setting nil clears only a pull request link.
    var pullRequest: PullRequestReference? {
        get { link?.pullRequest }
        set {
            if let newValue {
                link = .pullRequest(newValue)
            } else if link?.pullRequest != nil {
                link = nil
            }
        }
    }

    func markRemoved() { isRemoved = true }

    var title: String? { MarkdownStyle.title(in: markdown) }
    var boardTitle: String { value.boardTitle }
    func windowTitle(profileName: String?) -> String { value.windowTitle(profileName: profileName) }
}

@MainActor @Observable
final class AppStore {
    /// This store's own theme; no window reads another store's.
    let theme = ThemeController()
    /// The clock that redraws this profile's ages, shared with every other profile.
    let clock: MinuteClock
    /// Everything saved except the notes and the board's frame; `snapshot()` puts them back.
    var base = AppState()
    /// One observed model per note, in board order.
    var notes: [NoteModel] = []
    /// The board window's frame. Nothing observes it, so moving the board redraws nothing.
    @ObservationIgnored var boardFrame: WindowFrame?
    /// The frames of modules' own windows, kept out of `base` like the board's.
    @ObservationIgnored var moduleFrames: [String: WindowFrame] = [:]
    /// Kept out of `base` so note views follow it without redrawing when anything else changes.
    var showsChecklists = true
    /// Kept out of `base` like `showsChecklists`.
    var secureNotesEnabled = false
    var hidesNotePreviews = false
    var isLoaded = false
    var saveError: String? {
        didSet { if let saveError, oldValue == nil { Announcement.post(saveError) } }
    }
    /// A new installation asks once before using an existing GitHub CLI login.
    var offersGitHubSetup = false
    var storageNeedsRecovery = false { didSet { if !storageNeedsRecovery { needsNewerStow = false } } }
    /// The saved data is a newer Stow's, so updating opens it and a recovery isn't offered.
    private(set) var needsNewerStow = false
    /// Each module's refreshes and memory this session, GitHub's too.
    let moduleRuns: [String: ModuleRun]
    /// The cards whose details are open this session.
    var expandedItems: Set<ModuleItemKey> = []
    /// Board notes shown open this session; `boardLayout` decides the starting state.
    var expandedNoteIDs: Set<UUID> = []
    /// A note started by clicking the Notes area, kept only once something is typed into it.
    var draftNoteID: UUID?
    /// Notes made plain whose text is still in the Keychain too, until a save holds it.
    var madePlainIDs: Set<UUID> = []
    var loadingDetails: Set<ModuleItemKey> = []
    var accessoryResults: [UUID: AccessoryResult] = [:]
    var focusNoteID: UUID?
    /// The note opened or shown last, where the Note menu goes on from, and its place in Notes.
    @ObservationIgnored var lastOpened: (id: UUID, index: Int?)?
    var focusRequestID = UUID()
    var isTerminating = false
    /// True while the profile is hidden, when refreshes and accessories pause.
    var isPaused = false {
        didSet {
            guard oldValue, !isPaused else { return }
            runOwned { store in
                await store.refresh()
                // A profile closed while GitHub answered starts nothing more.
                guard !store.isStopped else { return }
                await store.refreshAccessories()
                await store.refreshModules(.timer)
            }
        }
    }
    var onDetach: ((UUID) -> Void)?
    var onDelete: ((UUID) -> Void)?
    /// Opens, closes and levels modules' own windows to match the store.
    var onModuleWindowsChange: (() -> Void)?
    var onShowModule: ((String) -> Void)?
    var onAppearanceChange: (() -> Void)?
    var onBoardLevelChange: (() -> Void)?
    /// Retitles note windows after Hide note previews changes.
    var onPreviewsChange: (() -> Void)?
    var onRestoreWindows: (() -> Void)?
    var notesDirectory: URL
    var noteFileMessage: String? {
        didSet { if let noteFileMessage, noteFileMessage != oldValue { Announcement.post(noteFileMessage) } }
    }
    var isRestoringBackup = false
    var conflictNoteIDs: Set<UUID> = []
    let stateURL: URL
    /// The folder holding every profile. A `gh` inside it is never launched.
    let dataFolder: URL
    let isDemo: Bool
    /// A profile this Mac has not seen before, which opens with GitHub and accessories off.
    let isArrival: Bool
    /// An arrival whose folder is its own, such as one put back from the Trash, still finds its secure notes' text.
    let arrivalKeepsSecrets: Bool
    let sampleID = "org.stow.sample"
    @ObservationIgnored let repository: StateRepository
    @ObservationIgnored let accessoryHost: AccessoryHost
    /// Every module but GitHub, in the board's order.
    @ObservationIgnored let otherModules: [any StowModule]
    /// GitHub, then the others, in the order the board lists them.
    @ObservationIgnored let moduleIDs: [String]
    /// Runs every module, GitHub's too. Another account or `gh` starts a new one.
    @ObservationIgnored lazy var modules = makeModules()
    /// Makes the store for a profile's secret scope.
    @ObservationIgnored private let makeSecrets: (String) -> any SecretStore
    @ObservationIgnored private var madeSecrets: (scope: String, store: any SecretStore)?
    /// Where this profile's secure notes keep their secrets, named by the scope saved in its state.
    var secrets: any SecretStore { secrets(in: base.secretScope) }
    private func secrets(in secretScope: UUID?) -> any SecretStore {
        let scope = secretScope?.uuidString ?? "unscoped"
        if let madeSecrets, madeSecrets.scope == scope { return madeSecrets.store }
        let store = makeSecrets(scope)
        madeSecrets = (scope, store)
        return store
    }
    @ObservationIgnored let githubOverride: (any GitHubClient)?
    @ObservationIgnored let githubClientFactory: (@MainActor (URL) -> any GitHubClient)?
    /// The newest module refresh asked for.
    @ObservationIgnored var moduleRevision: UInt64 = 0
    @ObservationIgnored var githubClient: (any GitHubClient)?
    @ObservationIgnored var detailTasks: [ModuleItemKey: Task<Void, Never>] = [:]
    @ObservationIgnored var detailTokens: [ModuleItemKey: UUID] = [:]
    @ObservationIgnored var accessoryRuns: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var accessoryTokens: [UUID: UUID] = [:]
    @ObservationIgnored var saveTask: Task<Void, Never>?
    @ObservationIgnored var persistenceTask: Task<Bool, Never>?
    @ObservationIgnored var restoreTask: Task<Bool, Never>?
    @ObservationIgnored var recoveryTask: Task<Void, Never>?
    /// The final save of the quit in progress.
    @ObservationIgnored var terminationTask: Task<Bool, Never>?
    /// Reopens the repository after a quit the person cancelled. Writes wait for it.
    @ObservationIgnored var reopenTask: Task<Void, Never>?
    /// Refreshes and accessory runs the store started itself; `stop()` cancels them.
    @ObservationIgnored private(set) var ownedTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var notesPresenter: NotesFolderPresenter?
    @ObservationIgnored var notesWatcher: NotesFolderWatcher?
    @ObservationIgnored var changeRevision: UInt64 = 0
    @ObservationIgnored var persistedRevision: UInt64 = 0
    @ObservationIgnored var deletedNoteIDs: Set<UUID> = []
    @ObservationIgnored private(set) var isStopped = false
    @ObservationIgnored private(set) var refreshTimer: Task<Void, Never>?
    @ObservationIgnored private(set) var moduleTimer: Task<Void, Never>?
    /// The time scheduled refreshes compare with a module's last attempt; tests replace it.
    @ObservationIgnored var now: () -> ContinuousClock.Instant = { .now }
    @ObservationIgnored private(set) var accessoryTask: Task<Void, Never>?
    /// How often the refresh and accessory loops wake; tests shorten it.
    @ObservationIgnored var backgroundInterval: Duration = .seconds(120)
    @ObservationIgnored var sessionGeneration = 0

    /// Without a data folder, the profile's own folder stands in for it.
    init(
        stateURL: URL, dataFolder: URL? = nil, isDemo: Bool = false, githubClient: (any GitHubClient)? = nil,
        githubClientFactory: (@MainActor (URL) -> any GitHubClient)? = nil,
        accessoryProviders: [any AccessoryProvider] = [SyntheticAccessoryProvider()], arrival: Bool = false,
        arrivalKeepsSecrets: Bool = false, clock: MinuteClock = .shared, secrets: (any SecretStore)? = nil,
        makeSecrets: ((String) -> any SecretStore)? = nil, modules: [any StowModule] = BuiltInModules.all
    ) {
        otherModules = modules
        moduleIDs = [GitHubModuleID.module] + modules.map(\.descriptor.id)
        moduleRuns = Dictionary(moduleIDs.map { ($0, ModuleRun()) }, uniquingKeysWith: { first, _ in first })
        let fixed = secrets ?? (isDemo ? InMemorySecretStore() : nil)
        self.makeSecrets = fixed.map { store in { _ in store } } ?? makeSecrets ?? SecretStores.make
        self.stateURL = stateURL
        self.clock = clock
        self.dataFolder = dataFolder ?? stateURL.deletingLastPathComponent()
        self.notesDirectory = stateURL.deletingLastPathComponent().appendingPathComponent("notes", isDirectory: true)
        self.isDemo = isDemo
        self.isArrival = arrival
        self.arrivalKeepsSecrets = arrivalKeepsSecrets
        self.githubOverride = githubClient
        self.githubClientFactory = githubClientFactory
        self.accessoryHost = AccessoryHost(providers: accessoryProviders)
        repository = StateRepository(url: stateURL)
    }

    func start() async {
        do {
            adopt(try await repository.load())
            if !isDemo, !(await repository.foundSavedIndex) {
                // A new installation starts with GitHub off.
                base.githubEnabled = false
                offersGitHubSetup = true
            }
        } catch {
            storageNeedsRecovery = true
            if case .unsupportedVersion(let version) = error as? StateError {
                needsNewerStow = version > AppState.currentVersion
            }
            notesDirectory = await repository.notesDirectory
            saveError = openingFailure(error)
            // Unreadable state starts with GitHub and accessories off.
            base = base.preparedForArrival()
            offersGitHubSetup = !isDemo
        }
        // Whatever its saved state says, a profile not seen before must not turn GitHub or accessories on here.
        if isArrival { base = base.preparedForArrival(keepingSecretScope: arrivalKeepsSecrets) }
        if isDemo && notes.isEmpty && !storageNeedsRecovery {
            adopt(DemoContent.state())
            // Demo content sets which of its cards are fresh.
            run(of: GitHubModuleID.module).isStale = false
        }
        theme.apply(base.appearance)
        if !base.boardLayout.notesStartCollapsed {
            expandedNoteIDs = Set(notes.map(\.id))
        }
        isLoaded = true
        if !storageNeedsRecovery {
            _ = await persist()
            await watchNotesFolder()
        }
        configureGitHub()
        // A store stopped while it loaded starts no timers.
        guard !isStopped else { return }
        refreshTimer = repeating(every: backgroundInterval, immediately: false) { await $0.refresh() }
        accessoryTask = repeating(every: backgroundInterval, immediately: true) {
            $0.removeExpiredSecureNotes()
            await $0.refreshAccessories()
        }
        // Its own loop, so a slow module holds up neither accessories nor expiring notes.
        moduleTimer = repeating(every: backgroundInterval, immediately: true) { await $0.refreshModules(.timer) }
    }

    /// The one value for saves, transfers, and backups. Views never read it.
    func snapshot() -> AppState {
        var state = base
        state.notes = notes.map(\.value)
        state.boardFrame = boardFrame
        for (id, frame) in moduleFrames { state.moduleWindows[id]?.frame = frame }
        state.showsChecklists = showsChecklists
        state.secureNotesEnabled = secureNotesEnabled
        state.hidesNotePreviews = hidesNotePreviews
        return state
    }

    /// Replaces the whole state: the notes become new models and the board's frame leaves `base`.
    func adopt(_ state: AppState) {
        for note in notes { note.markRemoved() }
        // Text another app wrote into a secure note's file is kept as a note of its own.
        notes = state.notes.flatMap { note -> [NoteModel] in
            guard note.secure != nil, !note.markdown.isEmpty else { return [NoteModel(note)] }
            // Text left there when Stow stopped before emptying the file is already in the note's secret.
            let secret = try? secrets(in: state.secretScope).secret(for: note.id)
            if let secret, secretHolds(secret, text: note.markdown) { return [NoteModel(note)] }
            return [NoteModel(Note(markdown: note.markdown)), NoteModel(note)]
        }
        boardFrame = state.boardFrame
        moduleFrames = state.moduleWindows.compactMapValues(\.frame)
        showsChecklists = state.showsChecklists
        secureNotesEnabled = state.secureNotesEnabled
        hidesNotePreviews = state.hidesNotePreviews
        var rest = state
        rest.notes = []
        rest.boardFrame = nil
        for id in moduleFrames.keys { rest.moduleWindows[id]?.frame = nil }
        rest.showsChecklists = true
        rest.secureNotesEnabled = false
        rest.hidesNotePreviews = false
        base = rest
    }

    /// Runs `work` every `interval` until cancelled or the store is gone, holding the store only while it runs.
    private func repeating(
        every interval: Duration, immediately: Bool, _ work: @escaping @MainActor (AppStore) async -> Void
    ) -> Task<Void, Never> {
        Task { [weak self] in
            var waits = !immediately
            while !Task.isCancelled {
                if waits { try? await Task.sleep(for: interval) }
                waits = true
                guard !Task.isCancelled, let self else { return }
                await work(self)
            }
        }
    }

    /// Runs `work` in a task `stop()` cancels, holding the store only while it runs.
    func runOwned(_ work: @escaping @MainActor (AppStore) async -> Void) {
        let id = UUID()
        ownedTasks[id] = Task { [weak self] in
            guard let self else { return }
            await work(self)
            ownedTasks[id] = nil
        }
    }

    func cancelDetails() {
        for task in detailTasks.values { task.cancel() }
        detailTasks.removeAll()
        detailTokens.removeAll()
        loadingDetails.removeAll()
    }

    /// Stops for good: ends timers, watchers, refreshes and accessories, and saves nothing afterwards.
    func stop() {
        isStopped = true
        // A refresh or detail request still running is discarded when it returns.
        sessionGeneration += 1
        notesWatcher?.stop()
        notesWatcher = nil
        if let notesPresenter { NSFileCoordinator.removeFilePresenter(notesPresenter) }
        notesPresenter = nil
        cancelDetails()
        for task in accessoryRuns.values { task.cancel() }
        accessoryRuns.removeAll()
        refreshTimer?.cancel()
        accessoryTask?.cancel()
        moduleTimer?.cancel()
        saveTask?.cancel()
        for task in ownedTasks.values { task.cancel() }
        ownedTasks.removeAll()
        cancelModuleRefreshes()
    }

    static func openLink(_ url: URL) {
        guard url.isWebLink else { return }
        NSWorkspace.shared.open(url)
    }
}
