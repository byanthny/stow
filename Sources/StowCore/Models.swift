import Foundation
import StowExtensionSDK

public struct PullRequestReference: Codable, Hashable, Sendable, Identifiable {
    public var host: String
    public var owner: String
    public var repository: String
    public var number: Int
    /// The numbers a pull request on GitHub can have.
    static let numbers = 1...Int(Int32.max)
    public var id: String { "\(host.lowercased())/\(owner.lowercased())/\(repository.lowercased())/\(number)" }
    /// The pull request on github.com, the only host Stow reads, whatever `host` says.
    public var url: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "github.com"
        components.path = "/\(owner)/\(repository)/pull/\(number)"
        return components.url ?? URL(string: "https://github.com")!
    }
    public var displayName: String { "\(owner)/\(repository) #\(number)" }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public init(host: String = "github.com", owner: String, repository: String, number: Int) {
        self.host = host
        self.owner = owner
        self.repository = repository
        self.number = number
    }
}

public struct WindowFrame: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct Note: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var markdown: String
    public var link: NoteLink?
    public var isDetached: Bool
    public var isAlwaysOnTop: Bool
    public var frame: WindowFrame?
    /// Nil uses the theme's note color.
    public var color: NoteColor?
    /// Set for a secure note, whose text is always empty; its secret is in a `SecretStore`.
    public var secure: SecureNote?
    public var createdAt: Date
    public var updatedAt: Date
    /// A `pullRequest` takes the place of `link`.
    public init(
        id: UUID = UUID(), markdown: String = "", pullRequest: PullRequestReference? = nil, link: NoteLink? = nil,
        isDetached: Bool = false, isAlwaysOnTop: Bool = true, frame: WindowFrame? = nil, color: NoteColor? = nil,
        secure: SecureNote? = nil, createdAt: Date = .now, updatedAt: Date = .now
    ) {
        self.id = id
        self.markdown = markdown
        self.link = pullRequest.map(NoteLink.pullRequest) ?? link
        self.isDetached = isDetached
        self.isAlwaysOnTop = isAlwaysOnTop
        self.frame = frame
        self.color = color
        self.secure = secure
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension Note {
    /// The note's title: its first line with text outside fenced code, without heading marks.
    public var title: String? { MarkdownStyle.title(in: markdown) }
}

public struct CheckSummary: Codable, Equatable, Sendable {
    public var name: String
    public var state: String
    public var url: URL?
    public init(name: String, state: String, url: URL? = nil) {
        self.name = name
        self.state = state
        self.url = url
    }
}

public struct ReviewSummary: Codable, Equatable, Sendable {
    public var author: String
    public var state: String
    public init(author: String, state: String) {
        self.author = author
        self.state = state
    }
}

public struct CommitSummary: Codable, Equatable, Sendable {
    /// The first line of the commit message.
    public var headline: String
    public var committedAt: Date?
    public init(headline: String, committedAt: Date? = nil) {
        self.headline = headline
        self.committedAt = committedAt
    }
}

public struct PullRequestDetails: Codable, Equatable, Sendable {
    public var checks: [CheckSummary]
    public var reviews: [ReviewSummary]
    public var unresolvedThreadCount: Int?
    public var latestComment: String?
    public var latestCommentAuthor: String?
    public var latestCommentAt: Date?
    /// The last few commits, newest first. Nil in details cached before Stow fetched them.
    public var commits: [CommitSummary]?
    public var fetchedAt: Date
    public var isComplete: Bool
    public init(
        checks: [CheckSummary] = [], reviews: [ReviewSummary] = [], unresolvedThreadCount: Int? = nil,
        latestComment: String? = nil, latestCommentAuthor: String? = nil, latestCommentAt: Date? = nil,
        commits: [CommitSummary]? = nil, fetchedAt: Date = .now, isComplete: Bool = true
    ) {
        self.checks = checks
        self.reviews = reviews
        self.unresolvedThreadCount = unresolvedThreadCount
        self.latestComment = latestComment
        self.latestCommentAuthor = latestCommentAuthor
        self.latestCommentAt = latestCommentAt
        self.commits = commits
        self.fetchedAt = fetchedAt
        self.isComplete = isComplete
    }
}

/// GitHub enum strings are retained verbatim so future values never decode as a known safe state.
public struct PullRequestSnapshot: Codable, Equatable, Sendable, Identifiable {
    public var reference: PullRequestReference
    public var nodeID: String?
    public var title: String
    public var authorLogin: String?
    public var isViewerAuthor: Bool?
    public var state: String
    public var isDraft: Bool?
    public var mergeable: String?
    public var mergeStateStatus: String?
    public var reviewDecision: String?
    public var checksState: String?
    public var checksKnown: Bool
    public var hasDirectReviewRequest: Bool?
    public var readinessIsComplete: Bool
    public var createdAt: Date?
    public var updatedAt: Date?
    public var fetchedAt: Date
    public var observedStateSince: Date
    public var terminalObservedAt: Date?
    public var isUnavailable: Bool
    public var isStale: Bool
    public var details: PullRequestDetails?
    /// The review conversations from the last refresh that read them all. Nil when unknown.
    public var reviewActivity: ReviewActivity?
    /// States of each reviewer's latest approving or rejecting review. Nil when unknown or cut short.
    public var latestReviewStates: [String]?
    /// True when the search for open pull requests you reviewed returned it. Nil otherwise.
    public var isReviewedByViewer: Bool?
    /// When you last submitted a review, from that search. Nil when unknown.
    public var viewerLatestReviewAt: Date?
    /// When the newest commit was committed, from that search. Nil when unknown.
    public var newestCommitAt: Date?
    public var id: String { reference.id }
    public init(
        reference: PullRequestReference, title: String, nodeID: String? = nil,
        authorLogin: String? = nil, isViewerAuthor: Bool? = nil, state: String = "OPEN",
        isDraft: Bool? = nil, mergeable: String? = nil, mergeStateStatus: String? = nil,
        reviewDecision: String? = nil, checksState: String? = nil, checksKnown: Bool = false,
        hasDirectReviewRequest: Bool? = nil, readinessIsComplete: Bool = false,
        createdAt: Date? = nil, updatedAt: Date? = nil, fetchedAt: Date = .now,
        observedStateSince: Date = .now, terminalObservedAt: Date? = nil,
        isUnavailable: Bool = false, isStale: Bool = false, details: PullRequestDetails? = nil
    ) {
        self.reference = reference
        self.title = title
        self.nodeID = nodeID
        self.authorLogin = authorLogin
        self.isViewerAuthor = isViewerAuthor
        self.state = state
        self.isDraft = isDraft
        self.mergeable = mergeable
        self.mergeStateStatus = mergeStateStatus
        self.reviewDecision = reviewDecision
        self.checksState = checksState
        self.checksKnown = checksKnown
        self.hasDirectReviewRequest = hasDirectReviewRequest
        self.readinessIsComplete = readinessIsComplete
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.fetchedAt = fetchedAt
        self.observedStateSince = observedStateSince
        self.terminalObservedAt = terminalObservedAt
        self.isUnavailable = isUnavailable
        self.isStale = isStale
        self.details = details
    }

    /// Marks the card as not refreshed, so it shows what GitHub said last time and can't be ready.
    public mutating func markStale() { isStale = true }
}

public struct ExtensionInstanceState: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var moduleID: String
    public var slot: AccessorySlot
    public var noteID: UUID?
    public var isEnabled: Bool
    public var configurationVersion: Int
    public var configuration: JSONValue
    public init(
        id: UUID = UUID(), moduleID: String, slot: AccessorySlot, noteID: UUID? = nil,
        isEnabled: Bool = false, configurationVersion: Int = 1, configuration: JSONValue = .object([:])
    ) {
        self.id = id
        self.moduleID = moduleID
        self.slot = slot
        self.noteID = noteID
        self.isEnabled = isEnabled
        self.configurationVersion = configurationVersion
        self.configuration = configuration
    }
}

/// A module turned on in a profile, with its settings. Off unless the person turns it on on this Mac.
public struct ModuleInstanceState: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var moduleID: String
    public var isEnabled: Bool
    public var configuration: JSONValue

    public init(id: UUID = UUID(), moduleID: String, isEnabled: Bool = false, configuration: JSONValue = .object([:])) {
        self.id = id
        self.moduleID = moduleID
        self.isEnabled = isEnabled
        self.configuration = configuration
    }
}

/// A module's own window, apart from the board.
public struct ModuleWindow: Codable, Equatable, Sendable {
    /// The module's sections show in the window instead of on the board.
    public var isOpen: Bool
    public var isAlwaysOnTop: Bool
    /// Where the window was last, also while it's closed.
    public var frame: WindowFrame?

    public init(isOpen: Bool = false, isAlwaysOnTop: Bool = true, frame: WindowFrame? = nil) {
        self.isOpen = isOpen
        self.isAlwaysOnTop = isAlwaysOnTop
        self.frame = frame
    }
}

/// The owners whose pull requests a profile shows. Empty means every owner.
public struct OwnerSelection: Codable, Equatable, Sendable {
    /// Unique ignoring case, sorted ignoring case, keeping the first spelling given.
    public private(set) var owners: [String]

    public init(_ owners: [String] = []) {
        var seen = Set<String>()
        self.owners = owners.filter { seen.insert($0.lowercased()).inserted }
            .sorted { $0.caseInsensitiveCompare($1) == .orderedAscending }
    }

    private enum CodingKeys: String, CodingKey { case owners }

    /// Saved state and backups are untrusted. An entry that isn't text, or that is empty or holds spaces, control or
    /// invisible characters, is dropped instead of rejecting the whole state. Any other name is kept, even one GitHub
    /// wouldn't accept today, so a damaged entry narrows the selection instead of widening it to every owner.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let entries = try container.decodeIfPresent([Entry].self, forKey: .owners) ?? []
        self.init(entries.compactMap(\.login).filter(Self.isSavedOwner))
    }

    /// One saved entry, which may not be text at all.
    private struct Entry: Decodable {
        let login: String?
        init(from decoder: any Decoder) throws { login = try? decoder.singleValueContainer().decode(String.self) }
    }

    /// An owner a profile can keep selected. Cards and pasted links can name older logins that end in a hyphen or
    /// repeat one, and managed users' logins with an underscore, so this is looser than Add owner…, which asks for a
    /// login GitHub accepts today (`isValidLogin`).
    private static func isSavedOwner(_ owner: String) -> Bool {
        let scalars = owner.unicodeScalars
        guard (1...100).contains(scalars.count) else { return false }
        return !scalars.contains { scalar in
            scalar.properties.isWhitespace || [.control, .format].contains(scalar.properties.generalCategory)
        }
    }

    public var isAll: Bool { owners.isEmpty }

    public func contains(_ owner: String) -> Bool {
        owners.contains { $0.caseInsensitiveCompare(owner) == .orderedSame }
    }

    /// A GitHub login: 1 to 39 ASCII letters, digits, or single hyphens or underscores, not at either end.
    public static func isValidLogin(_ login: String) -> Bool {
        let bytes = Array(login.utf8)
        guard (1...39).contains(bytes.count) else { return false }
        func isAlphanumeric(_ byte: UInt8) -> Bool {
            (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
        }
        guard isAlphanumeric(bytes[0]), isAlphanumeric(bytes[bytes.count - 1]) else { return false }
        for index in bytes.indices where !isAlphanumeric(bytes[index]) {
            guard [0x2D, 0x5F].contains(bytes[index]), isAlphanumeric(bytes[index - 1]), isAlphanumeric(bytes[index + 1]) else {
                return false
            }
        }
        return true
    }
}

public struct AppState: Codable, Equatable, Sendable {
    /// Schema 2 keeps module data under `modules`, `itemPins` and `itemDismissals`. Schema 1 files still load.
    public static let currentVersion = 2
    public var schemaVersion: Int = currentVersion
    public var notes: [Note] = []
    public var pins: [PullRequestReference] = []
    public var dismissedIDs: [String] = []
    public var pullRequests: [PullRequestSnapshot] = []
    public var boardFrame: WindowFrame?
    public var boardAlwaysOnTop: Bool = true
    public var githubEnabled: Bool = true
    public var ghExecutablePath: String?
    public var viewerLogin: String?
    public var lastRefreshAt: Date?
    public var extensionInstances: [ExtensionInstanceState] = []
    public var appearance: AppearanceSettings = .default
    public var collapsedSections: [String] = []
    public var boardLayout = BoardLayout()
    public var ownerSelection = OwnerSelection()
    public var keepsOnlySelectedOwners = false
    /// How long unpinned merged and closed cards stay. Older versions don't know it and drop it when they save.
    public var terminalCardKeepTime = TerminalCardKeepTime.default
    public var hideKeepsAlwaysOnTopNotes = false
    /// Switching to another profile hides this one. Read from the profile being left.
    public var hidesWhenSwitchingAway = true
    /// When each card's review comments were last seen, by pull request ID. Older versions drop it when they save.
    public var reviewSeenAt: [String: Date] {
        get { storedReviewSeenAt ?? [:] }
        set { storedReviewSeenAt = newValue.isEmpty ? nil : newValue }
    }
    private var storedReviewSeenAt: [String: Date]?
    /// Open sections that start collapsed, such as Merged. Older versions drop it when they save.
    public var expandedSections: [String] {
        get { storedExpandedSections ?? [] }
        set { storedExpandedSections = newValue.isEmpty ? nil : newValue }
    }
    private var storedExpandedSections: [String]?
    /// Each refresh also searches for open pull requests you reviewed. Older versions drop it when they save.
    public var keepsReviewedPullRequests: Bool {
        get { storedKeepsReviewedPullRequests ?? false }
        set { storedKeepsReviewedPullRequests = newValue ? true : nil }
    }
    private var storedKeepsReviewedPullRequests: Bool?
    /// Modules other than GitHub, such as the sample cards. Older versions drop it when they save.
    public var moduleInstances: [ModuleInstanceState] {
        get { storedModuleInstances ?? [] }
        set { storedModuleInstances = newValue.isEmpty ? nil : newValue }
    }
    private var storedModuleInstances: [ModuleInstanceState]?
    /// The windows modules have been given, by module ID. Older versions drop them when they save.
    public var moduleWindows: [String: ModuleWindow] {
        get { storedModuleWindows ?? [:] }
        set { storedModuleWindows = newValue.isEmpty ? nil : newValue }
    }
    private var storedModuleWindows: [String: ModuleWindow]?
    /// Task-list lines in notes show boxes to tick, until turned off. Older versions drop it when they save.
    public var showsChecklists: Bool {
        get { storedShowsChecklists ?? true }
        set { storedShowsChecklists = newValue ? nil : false }
    }
    private var storedShowsChecklists: Bool?
    /// Secure notes can be made and notes made secure. Existing secure notes show either way. Older versions drop it
    /// when they save.
    public var secureNotesEnabled: Bool {
        get { storedSecureNotesEnabled ?? false }
        set { storedSecureNotesEnabled = newValue ? true : nil }
    }
    private var storedSecureNotesEnabled: Bool?
    /// The board, window titles, and the menu bar hide what notes say until shown. Older versions drop it when they
    /// save.
    public var hidesNotePreviews: Bool {
        get { storedHidesNotePreviews ?? false }
        set { storedHidesNotePreviews = newValue ? true : nil }
    }
    private var storedHidesNotePreviews: Bool?
    /// Names this profile's secure note secrets in the Keychain. Set with the first secure note; kept on this Mac,
    /// never in a backup.
    public var secretScope: UUID?
    /// What's saved for modules other than GitHub, by module ID, also for ones this version doesn't have.
    var otherModules: [String: OtherModule] = [:]
    public init() {}

    /// A module's data, and its slot without the configuration, which is in `moduleInstances`.
    struct OtherModule: Equatable, Sendable {
        var state = ModuleState()
        var slot = ModuleSlot()
    }
    /// A module's entry under `modules` in a schema 2 file.
    private struct SavedModule: Codable {
        var state: ModuleState
        var identity: ModuleIdentity?
        var lastRefreshAt: Date?
        var seenAt: [String: Date]?
    }
    private struct ItemPin: Codable, Equatable, Sendable {
        var moduleID: String
        var itemID: String
        var data: JSONValue?
    }
    private struct ItemDismissal: Codable, Equatable, Sendable {
        var moduleID: String
        var itemID: String
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, notes, pins, dismissedIDs, pullRequests, boardFrame, boardAlwaysOnTop, githubEnabled
        case ghExecutablePath, viewerLogin, lastRefreshAt, extensionInstances, appearance, collapsedSections
        case boardLayout, ownerSelection, keepsOnlySelectedOwners, hideKeepsAlwaysOnTopNotes, hidesWhenSwitchingAway
        case terminalCardKeepTime
        case storedReviewSeenAt = "reviewSeenAt"
        case storedExpandedSections = "expandedSections"
        case storedKeepsReviewedPullRequests = "keepsReviewedPullRequests"
        case secretScope
        case storedShowsChecklists = "showsChecklists"
        case storedSecureNotesEnabled = "secureNotesEnabled"
        case storedHidesNotePreviews = "hidesNotePreviews"
        case storedModuleInstances = "moduleInstances"
        case storedModuleWindows = "moduleWindows"
        case modules, itemPins, itemDismissals
    }

    /// One saved module instance; an unreadable one reads as nil and is dropped.
    private struct SavedModuleInstance: Decodable {
        let instance: ModuleInstanceState?
        init(from decoder: any Decoder) throws { instance = try? ModuleInstanceState(from: decoder) }
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        notes = try container.decode([Note].self, forKey: .notes)
        if schemaVersion == 1 {
            pins = try container.decode([PullRequestReference].self, forKey: .pins)
            dismissedIDs = try container.decode([String].self, forKey: .dismissedIDs)
            pullRequests = try container.decode([PullRequestSnapshot].self, forKey: .pullRequests)
            viewerLogin = try container.decodeIfPresent(String.self, forKey: .viewerLogin)
            lastRefreshAt = try container.decodeIfPresent(Date.self, forKey: .lastRefreshAt)
            // Read as schema 2; the next save writes schema 2.
            schemaVersion = Self.currentVersion
        } else {
            try decodeModules(from: container)
        }
        // A number GitHub never gives would keep the whole board from being drawn.
        pins.removeAll { !PullRequestReference.numbers.contains($0.number) }
        pullRequests.removeAll { !PullRequestReference.numbers.contains($0.reference.number) }
        boardFrame = try container.decodeIfPresent(WindowFrame.self, forKey: .boardFrame)
        boardAlwaysOnTop = try container.decodeIfPresent(Bool.self, forKey: .boardAlwaysOnTop) ?? true
        githubEnabled = try container.decode(Bool.self, forKey: .githubEnabled)
        ghExecutablePath = try container.decodeIfPresent(String.self, forKey: .ghExecutablePath)
        extensionInstances = try container.decode([ExtensionInstanceState].self, forKey: .extensionInstances)
        appearance = try container.decodeIfPresent(AppearanceSettings.self, forKey: .appearance) ?? .default
        collapsedSections = try container.decodeIfPresent([String].self, forKey: .collapsedSections) ?? []
        boardLayout = try container.decodeIfPresent(BoardLayout.self, forKey: .boardLayout) ?? BoardLayout()
        ownerSelection = try container.decodeIfPresent(OwnerSelection.self, forKey: .ownerSelection) ?? OwnerSelection()
        keepsOnlySelectedOwners = try container.decodeIfPresent(Bool.self, forKey: .keepsOnlySelectedOwners) ?? false
        // A missing or unknown value keeps cards a day, as 0.3.0 did, rather than rejecting the state.
        let keepTimeName = try? container.decodeIfPresent(String.self, forKey: .terminalCardKeepTime)
        terminalCardKeepTime = keepTimeName.flatMap(TerminalCardKeepTime.init(rawValue:)) ?? .default
        hideKeepsAlwaysOnTopNotes =
            try container.decodeIfPresent(Bool.self, forKey: .hideKeepsAlwaysOnTopNotes) ?? false
        hidesWhenSwitchingAway = try container.decodeIfPresent(Bool.self, forKey: .hidesWhenSwitchingAway) ?? true
        // Unreadable seen dates read as none.
        reviewSeenAt = (try? container.decodeIfPresent([String: Date].self, forKey: .storedReviewSeenAt)) ?? [:]
        // An unreadable list reads as none open.
        expandedSections = (try? container.decodeIfPresent([String].self, forKey: .storedExpandedSections)) ?? []
        // A missing or unreadable value reads as off.
        keepsReviewedPullRequests =
            (try? container.decodeIfPresent(Bool.self, forKey: .storedKeepsReviewedPullRequests)) == true
        // An unreadable list reads as none; an unreadable entry is dropped.
        moduleInstances =
            ((try? container.decodeIfPresent([SavedModuleInstance].self, forKey: .storedModuleInstances)) ?? [])
            .compactMap(\.instance)
        // Unreadable windows read as none, which leaves their modules on the board.
        moduleWindows =
            (try? container.decodeIfPresent([String: ModuleWindow].self, forKey: .storedModuleWindows)) ?? [:]
        // An unreadable value reads as none.
        secretScope = try? container.decodeIfPresent(UUID.self, forKey: .secretScope)
        // A missing or unreadable value reads as on; only a saved off stays off.
        showsChecklists = (try? container.decodeIfPresent(Bool.self, forKey: .storedShowsChecklists)) != false
        // Missing or unreadable values read as off.
        secureNotesEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .storedSecureNotesEnabled)) == true
        hidesNotePreviews = (try? container.decodeIfPresent(Bool.self, forKey: .storedHidesNotePreviews)) == true
    }

    /// Every module's data, pins, and dismissals from the module keys. A damaged entry rejects the state,
    /// so the repository preserves the file instead of dropping cards.
    private mutating func decodeModules(from container: KeyedDecodingContainer<CodingKeys>) throws {
        let github = GitHubModuleID.module
        if container.contains(.modules) {
            let modules = try container.nestedContainer(keyedBy: ModuleKey.self, forKey: .modules)
            for key in modules.allKeys {
                if key.stringValue == github {
                    let saved = try modules.decode(GitHubSavedModule.self, forKey: key)
                    pullRequests = saved.state.data.pullRequests
                    viewerLogin = saved.identity?.account
                    lastRefreshAt = saved.lastRefreshAt
                } else {
                    let saved = try modules.decode(SavedModule.self, forKey: key)
                    otherModules[key.stringValue] = OtherModule(
                        state: saved.state,
                        slot: ModuleSlot(
                            seenAt: saved.seenAt ?? [:], identity: saved.identity, lastRefreshAt: saved.lastRefreshAt))
                }
            }
        }
        for dismissal in try container.decodeIfPresent([ItemDismissal].self, forKey: .itemDismissals) ?? [] {
            if dismissal.moduleID == github {
                dismissedIDs.append(dismissal.itemID)
            } else {
                otherModules[dismissal.moduleID, default: .init()].slot.dismissedItemIDs.append(dismissal.itemID)
            }
        }
        for pin in try container.decodeIfPresent([ItemPin].self, forKey: .itemPins) ?? [] {
            guard pin.moduleID == github else {
                otherModules[pin.moduleID, default: .init()].slot.pins
                    .append(ModulePin(itemID: pin.itemID, data: pin.data))
                continue
            }
            // A number GitHub never gives is left out, as below.
            if case .object(let data)? = pin.data, case .number(let number)? = data["number"],
                number < 1 || number > Double(Int32.max)
            {
                continue
            }
            guard let reference = PullRequestReference(pin: ModulePin(itemID: pin.itemID, data: pin.data)) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .itemPins, in: container, debugDescription: "A GitHub pin has no pull request")
            }
            pins.append(reference)
        }
    }

    /// GitHub's entry under `modules`, typed so its dates are written as the rest of the file's are.
    private struct GitHubSavedModule: Codable {
        struct State: Codable {
            var version: Int
            var data: GitHubModuleState
        }
        var state: State
        var identity: ModuleIdentity?
        var lastRefreshAt: Date?
    }

    private struct ModuleKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private func encodeModules(to container: inout KeyedEncodingContainer<CodingKeys>) throws {
        let github = GitHubModuleID.module
        var modules = container.nestedContainer(keyedBy: ModuleKey.self, forKey: .modules)
        try modules.encode(
            GitHubSavedModule(
                state: .init(version: GitHubModuleState.version, data: GitHubModuleState(pullRequests: pullRequests)),
                identity: viewerLogin.map(ModuleIdentity.init), lastRefreshAt: lastRefreshAt),
            forKey: ModuleKey(stringValue: github))
        var itemPins = pins.map(\.modulePin).map { ItemPin(moduleID: github, itemID: $0.itemID, data: $0.data) }
        var dismissals = dismissedIDs.map { ItemDismissal(moduleID: github, itemID: $0) }
        for (id, module) in otherModules.sorted(by: { $0.key < $1.key }) {
            let slot = module.slot
            // Dates are written in whole seconds; rounded up, what was seen still counts as seen.
            let seenAt = slot.seenAt.mapValues {
                Date(timeIntervalSinceReferenceDate: $0.timeIntervalSinceReferenceDate.rounded(.up))
            }
            try modules.encode(
                SavedModule(
                    state: module.state, identity: slot.identity, lastRefreshAt: slot.lastRefreshAt,
                    seenAt: seenAt.isEmpty ? nil : seenAt),
                forKey: ModuleKey(stringValue: id))
            itemPins += slot.pins.map { ItemPin(moduleID: id, itemID: $0.itemID, data: $0.data) }
            dismissals += slot.dismissedItemIDs.map { ItemDismissal(moduleID: id, itemID: $0) }
        }
        try container.encode(itemPins, forKey: .itemPins)
        try container.encode(dismissals, forKey: .itemDismissals)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(notes, forKey: .notes)
        if schemaVersion == 1 {
            // Older versions' keys, for tests that write their files.
            try container.encode(pins, forKey: .pins)
            try container.encode(dismissedIDs, forKey: .dismissedIDs)
            try container.encode(pullRequests, forKey: .pullRequests)
            try container.encodeIfPresent(viewerLogin, forKey: .viewerLogin)
            try container.encodeIfPresent(lastRefreshAt, forKey: .lastRefreshAt)
        } else {
            try encodeModules(to: &container)
        }
        try container.encodeIfPresent(boardFrame, forKey: .boardFrame)
        try container.encode(boardAlwaysOnTop, forKey: .boardAlwaysOnTop)
        try container.encode(githubEnabled, forKey: .githubEnabled)
        try container.encodeIfPresent(ghExecutablePath, forKey: .ghExecutablePath)
        try container.encode(extensionInstances, forKey: .extensionInstances)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(collapsedSections, forKey: .collapsedSections)
        try container.encode(boardLayout, forKey: .boardLayout)
        try container.encode(ownerSelection, forKey: .ownerSelection)
        try container.encode(keepsOnlySelectedOwners, forKey: .keepsOnlySelectedOwners)
        try container.encode(terminalCardKeepTime, forKey: .terminalCardKeepTime)
        try container.encode(hideKeepsAlwaysOnTopNotes, forKey: .hideKeepsAlwaysOnTopNotes)
        try container.encode(hidesWhenSwitchingAway, forKey: .hidesWhenSwitchingAway)
        try container.encodeIfPresent(storedReviewSeenAt, forKey: .storedReviewSeenAt)
        try container.encodeIfPresent(storedExpandedSections, forKey: .storedExpandedSections)
        try container.encodeIfPresent(storedKeepsReviewedPullRequests, forKey: .storedKeepsReviewedPullRequests)
        try container.encodeIfPresent(storedModuleInstances, forKey: .storedModuleInstances)
        try container.encodeIfPresent(storedModuleWindows, forKey: .storedModuleWindows)
        try container.encodeIfPresent(storedShowsChecklists, forKey: .storedShowsChecklists)
        try container.encodeIfPresent(storedSecureNotesEnabled, forKey: .storedSecureNotesEnabled)
        try container.encodeIfPresent(storedHidesNotePreviews, forKey: .storedHidesNotePreviews)
        try container.encodeIfPresent(secretScope, forKey: .secretScope)
    }
}

extension AppState {
    /// Whether a board section is collapsed; Merged starts collapsed until opened.
    public func sectionIsCollapsed(_ id: String) -> Bool {
        if BoardLayout.Section(rawValue: id)?.startsCollapsed == true { return !expandedSections.contains(id) }
        return collapsedSections.contains(id)
    }

    /// Collapses an open section or opens a collapsed one.
    public mutating func toggleSection(_ id: String) {
        if BoardLayout.Section(rawValue: id)?.startsCollapsed == true {
            if expandedSections.contains(id) {
                expandedSections.removeAll { $0 == id }
            } else {
                expandedSections.append(id)
            }
        } else if collapsedSections.contains(id) {
            collapsedSections.removeAll { $0 == id }
        } else {
            collapsedSections.append(id)
        }
    }
}

extension Note {
    /// A detached note's window title: its title line, with the profile's name once names show.
    public func windowTitle(profileName: String?) -> String {
        profileName.map { "\(boardTitle) — \($0)" } ?? boardTitle
    }

    /// The note's title for one-line rows. A secure note shows only the title it was given.
    public var boardTitle: String {
        if let secure { return secure.title.isEmpty ? "Secure note" : secure.title }
        return title ?? "Untitled note"
    }
}
