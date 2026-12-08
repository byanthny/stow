import Foundation

/// A module's tone for a status, an indicator or a banner. The host picks the color and icon.
public enum ModuleTone: String, Codable, Equatable, Sendable, CaseIterable {
    case success, failure, pending, neutral
}

/// A card's outline: green for success, purple for done.
public enum ModuleOutline: String, Codable, Equatable, Sendable, CaseIterable {
    case success, done
}

/// A piece of a card's eyebrow line.
public struct TextRun: Codable, Equatable, Sendable {
    public enum Style: String, Codable, Equatable, Sendable { case plain, accent, muted }
    public var text: String
    public var style: Style

    public init(_ text: String, style: Style = .plain) {
        self.text = text
        self.style = style
    }
}

/// The card's state line: a headline in its tone, then further facts.
public struct StatusLine: Codable, Equatable, Sendable {
    public var headline: String?
    public var tone: ModuleTone
    public var notes: [String]

    public init(headline: String? = nil, tone: ModuleTone = .neutral, notes: [String] = []) {
        self.headline = headline
        self.tone = tone
        self.notes = notes
    }
}

/// The card's second line, such as its checks. A nil tone shows no icon.
public struct Indicator: Codable, Equatable, Sendable {
    public var label: String
    public var tone: ModuleTone?

    public init(label: String, tone: ModuleTone? = nil) {
        self.label = label
        self.tone = tone
    }
}

/// A labeled date; the host keeps its age current.
public struct Timestamp: Codable, Equatable, Sendable {
    public var label: String
    public var date: Date

    public init(_ label: String, _ date: Date) {
        self.label = label
        self.date = date
    }
}

/// What the host offers on a card.
public struct CardActions: Codable, Equatable, Sendable {
    public var pin: Bool
    public var dismiss: Bool
    public var addNote: Bool

    public init(pin: Bool = true, dismiss: Bool = true, addNote: Bool = true) {
        self.pin = pin
        self.dismiss = dismiss
        self.addNote = addNote
    }
}

/// A further web link on a card.
public struct CardLink: Codable, Equatable, Sendable {
    public var title: String
    public var url: String

    public init(title: String, url: String) {
        self.title = title
        self.url = url
    }
}

/// One card. Its ID is opaque to the host and unique within the module.
public struct ModuleCard: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// One of the module's sections, or the shared `stow.watching`.
    public var sectionID: String
    public var eyebrow: [TextRun]
    public var title: String
    public var link: String?
    public var status: StatusLine?
    public var indicator: Indicator?
    public var timestamp: Timestamp?
    public var isStale: Bool
    public var outline: ModuleOutline?
    /// Picks the eyebrow's accent color; cards with the same key share it.
    public var accentKey: String?
    public var facetValues: [String: String]
    /// Shown for the card while its section is collapsed.
    public var summary: String?
    public var facts: [Timestamp]
    public var hasDetails: Bool
    public var actions: CardActions
    public var links: [CardLink]

    public init(
        id: String, sectionID: String, eyebrow: [TextRun] = [], title: String, link: String? = nil,
        status: StatusLine? = nil, indicator: Indicator? = nil, timestamp: Timestamp? = nil, isStale: Bool = false,
        outline: ModuleOutline? = nil, accentKey: String? = nil, facetValues: [String: String] = [:],
        summary: String? = nil, facts: [Timestamp] = [], hasDetails: Bool = false, actions: CardActions = .init(),
        links: [CardLink] = []
    ) {
        self.id = id
        self.sectionID = sectionID
        self.eyebrow = eyebrow
        self.title = title
        self.link = link
        self.status = status
        self.indicator = indicator
        self.timestamp = timestamp
        self.isStale = isStale
        self.outline = outline
        self.accentKey = accentKey
        self.facetValues = facetValues
        self.summary = summary
        self.facts = facts
        self.hasDetails = hasDetails
        self.actions = actions
        self.links = links
    }
}

/// A line above the board's sections, such as a sign-in problem.
public struct ModuleBanner: Codable, Equatable, Sendable {
    public var text: String
    public var tone: ModuleTone

    public init(_ text: String, tone: ModuleTone = .neutral) {
        self.text = text
        self.tone = tone
    }
}

public struct ModuleBoard: Codable, Equatable, Sendable {
    public var cards: [ModuleCard]
    public var banners: [ModuleBanner]
    /// Asks the host for a refresh soon, such as after a pin of an item the module hasn't fetched.
    public var wantsRefresh: Bool

    public init(cards: [ModuleCard] = [], banners: [ModuleBanner] = [], wantsRefresh: Bool = false) {
        self.cards = cards
        self.banners = banners
        self.wantsRefresh = wantsRefresh
    }
}

/// The account a module reads as.
public struct ModuleIdentity: Codable, Equatable, Sendable {
    public var account: String

    public init(account: String) { self.account = account }

    /// Accounts compare ignoring case.
    public func matches(_ other: ModuleIdentity) -> Bool {
        account.caseInsensitiveCompare(other.account) == .orderedSame
    }
}

/// What the host saves for a module between launches.
public struct ModuleState: Codable, Equatable, Sendable {
    public var version: Int
    public var data: JSONValue

    public init(version: Int = 1, data: JSONValue = .object([:])) {
        self.version = version
        self.data = data
    }
}

/// A pinned item, with the data the module attached when it was pinned.
public struct ModulePin: Codable, Equatable, Sendable {
    public var itemID: String
    public var data: JSONValue?

    public init(itemID: String, data: JSONValue? = nil) {
        self.itemID = itemID
        self.data = data
    }
}

public struct ModuleRequest: Codable, Equatable, Sendable {
    public var instanceID: UUID
    /// Echoed back in the result; the host rejects results older than the newest it has asked for.
    public var revision: UInt64
    public var requestedAt: Date
    public var configuration: JSONValue
    public var state: ModuleState
    public var pins: [ModulePin]
    public var facetSelections: [String: [String]]
    public var expectedIdentity: ModuleIdentity?
    /// True until something confirms the saved state this session.
    public var isStale: Bool

    public init(
        instanceID: UUID, revision: UInt64, requestedAt: Date = .now, configuration: JSONValue = .object([:]),
        state: ModuleState = .init(), pins: [ModulePin] = [], facetSelections: [String: [String]] = [:],
        expectedIdentity: ModuleIdentity? = nil, isStale: Bool = false
    ) {
        self.instanceID = instanceID
        self.revision = revision
        self.requestedAt = requestedAt
        self.configuration = configuration
        self.state = state
        self.pins = pins
        self.facetSelections = facetSelections
        self.expectedIdentity = expectedIdentity
        self.isStale = isStale
    }
}

public struct ModuleRefreshResult: Codable, Equatable, Sendable {
    public var revision: UInt64
    public var state: ModuleState
    public var identity: ModuleIdentity?
    public var board: ModuleBoard
    /// False when some data couldn't be read; the host keeps what it had for the rest.
    public var isComplete: Bool
    public var warning: String?
    public var refreshedAt: Date

    public init(
        revision: UInt64, state: ModuleState, identity: ModuleIdentity? = nil, board: ModuleBoard = .init(),
        isComplete: Bool = true, warning: String? = nil, refreshedAt: Date = .now
    ) {
        self.revision = revision
        self.state = state
        self.identity = identity
        self.board = board
        self.isComplete = isComplete
        self.warning = warning
        self.refreshedAt = refreshedAt
    }
}

public struct ModuleDetailsRequest: Codable, Equatable, Sendable {
    public var instanceID: UUID
    public var itemID: String
    public var configuration: JSONValue
    public var state: ModuleState

    public init(instanceID: UUID, itemID: String, configuration: JSONValue = .object([:]), state: ModuleState = .init())
    {
        self.instanceID = instanceID
        self.itemID = itemID
        self.configuration = configuration
        self.state = state
    }
}

public struct DetailRow: Codable, Equatable, Sendable {
    public var label: String
    public var value: String?
    public var url: String?
    public var tone: ModuleTone?

    public init(label: String, value: String? = nil, url: String? = nil, tone: ModuleTone? = nil) {
        self.label = label
        self.value = value
        self.url = url
        self.tone = tone
    }
}

public struct DetailBlock: Codable, Equatable, Sendable {
    public var title: String?
    public var rows: [DetailRow]

    public init(title: String? = nil, rows: [DetailRow]) {
        self.title = title
        self.rows = rows
    }
}

public struct ModuleDetails: Codable, Equatable, Sendable {
    public var blocks: [DetailBlock]
    public var isComplete: Bool
    public var fetchedAt: Date

    public init(blocks: [DetailBlock], isComplete: Bool = true, fetchedAt: Date = .now) {
        self.blocks = blocks
        self.isComplete = isComplete
        self.fetchedAt = fetchedAt
    }
}

/// A board section a module adds.
public struct ModuleSectionSpec: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var emptyText: String?
    /// Cards here mark a collapsed section as needing you.
    public var raisesAttention: Bool

    public init(id: String, title: String, emptyText: String? = nil, raisesAttention: Bool = false) {
        self.id = id
        self.title = title
        self.emptyText = emptyText
        self.raisesAttention = raisesAttention
    }
}

/// A value cards can be filtered and grouped by, such as a pull request's owner.
public struct ModuleFacetSpec: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var noun: String
    public var ignoresCase: Bool

    public init(id: String, title: String, noun: String, ignoresCase: Bool = true) {
        self.id = id
        self.title = title
        self.noun = noun
        self.ignoresCase = ignoresCase
    }
}

/// A setting the host draws for a module.
public struct ModuleSettingSpec: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: Codable, Equatable, Sendable {
        case toggle(default: Bool)
        case choice(options: [String], default: String)
        case number(range: ClosedRange<Int>, default: Int)
        case path
        case info
    }
    public var id: String
    public var title: String
    public var kind: Kind
    /// Kept per Mac, never in a profile's files or a backup.
    public var isMachineLocal: Bool

    public init(id: String, title: String, kind: Kind, isMachineLocal: Bool = false) {
        self.id = id
        self.title = title
        self.kind = kind
        self.isMachineLocal = isMachineLocal
    }
}

/// Web addresses a module recognizes, matched by the host without running module code.
public struct ModuleLinkPattern: Codable, Equatable, Sendable {
    public var host: String
    /// An anchored regular expression for the URL's path.
    public var pathPattern: String

    public init(host: String, pathPattern: String) {
        self.host = host
        self.pathPattern = pathPattern
    }
}

public struct RefreshPolicy: Codable, Equatable, Sendable {
    public var intervalSeconds: Int
    public var timeoutSeconds: Int
    public var onActivation: Bool

    public init(intervalSeconds: Int = 300, timeoutSeconds: Int = 60, onActivation: Bool = true) {
        self.intervalSeconds = intervalSeconds
        self.timeoutSeconds = timeoutSeconds
        self.onActivation = onActivation
    }
}

/// Plain data the host reads without running the module.
public struct ModuleManifest: Codable, Equatable, Sendable {
    public var stateVersion: Int
    public var enableTitle: String
    public var refresh: RefreshPolicy
    public var sections: [ModuleSectionSpec]
    public var facets: [ModuleFacetSpec]
    public var settings: [ModuleSettingSpec]
    public var linkPatterns: [ModuleLinkPattern]
    public var reportsIdentity: Bool
    public var hasDetails: Bool

    public init(
        stateVersion: Int = 1, enableTitle: String, refresh: RefreshPolicy = .init(),
        sections: [ModuleSectionSpec], facets: [ModuleFacetSpec] = [], settings: [ModuleSettingSpec] = [],
        linkPatterns: [ModuleLinkPattern] = [], reportsIdentity: Bool = false, hasDetails: Bool = false
    ) {
        self.stateVersion = stateVersion
        self.enableTitle = enableTitle
        self.refresh = refresh
        self.sections = sections
        self.facets = facets
        self.settings = settings
        self.linkPatterns = linkPatterns
        self.reportsIdentity = reportsIdentity
        self.hasDetails = hasDetails
    }
}

public enum ModuleError: Error, Codable, Equatable, Sendable {
    case unsupported
    case identityMismatch(ModuleIdentity)
    case failed(String)
}

/// The shared section other modules' cards can join.
public let watchingSectionID = "stow.watching"

/// A trusted, compiled-in module that adds sections and cards to the board. Its values are plain data; the host
/// alone decides how to draw them.
public protocol StowModule: Sendable {
    /// `apiVersion` 2.
    var descriptor: AccessoryDescriptor { get }
    var manifest: ModuleManifest { get }
    func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult
    /// Draws the board from saved state alone, without the network.
    func render(_ request: ModuleRequest) async throws -> ModuleBoard
    func details(_ request: ModuleDetailsRequest) async throws -> ModuleDetails
}

extension StowModule {
    public func details(_ request: ModuleDetailsRequest) async throws -> ModuleDetails {
        throw ModuleError.unsupported
    }
}
