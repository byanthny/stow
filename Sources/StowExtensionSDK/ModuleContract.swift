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

/// A count on a card's state line, such as its unresolved conversations, and what others added to it.
public struct CardBadge: Codable, Equatable, Sendable {
    public var count: Int
    /// What the count is in words, such as "2 unresolved conversations".
    public var label: String
    /// When others last added something. The host counts those since the card was last seen as new.
    public var additions: [Date]
    /// One addition's noun, such as "comment".
    public var additionNoun: String

    public init(count: Int, label: String, additions: [Date] = [], additionNoun: String = "item") {
        self.count = count
        self.label = label
        self.additions = additions
        self.additionNoun = additionNoun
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
    /// True when the module couldn't refresh the card, so it shows what was last read.
    public var isStale: Bool
    public var badge: CardBadge?
    public var outline: ModuleOutline?
    /// Picks the eyebrow's accent color; cards with the same key share it.
    public var accentKey: String?
    public var facetValues: [String: String]
    /// Shown for the card while its section is collapsed.
    public var summary: String?
    public var facts: [Timestamp]
    /// The card opens to show its details, facts and links. Without it, none of them show.
    public var hasDetails: Bool
    /// The details last fetched, or nil when there are none yet.
    public var details: ModuleDetails?
    public var actions: CardActions
    public var links: [CardLink]
    /// Kept with the pin when the card is pinned, so the module can find the item again.
    public var pinData: JSONValue?

    public init(
        id: String, sectionID: String, eyebrow: [TextRun] = [], title: String, link: String? = nil,
        status: StatusLine? = nil, indicator: Indicator? = nil, timestamp: Timestamp? = nil, isStale: Bool = false,
        badge: CardBadge? = nil, outline: ModuleOutline? = nil, accentKey: String? = nil,
        facetValues: [String: String] = [:], summary: String? = nil, facts: [Timestamp] = [],
        hasDetails: Bool = false, details: ModuleDetails? = nil, actions: CardActions = .init(),
        links: [CardLink] = [], pinData: JSONValue? = nil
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
        self.badge = badge
        self.outline = outline
        self.accentKey = accentKey
        self.facetValues = facetValues
        self.summary = summary
        self.facts = facts
        self.hasDetails = hasDetails
        self.details = details
        self.actions = actions
        self.links = links
        self.pinData = pinData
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

/// What a module keeps between calls: state the host saves, and memory it drops when the app quits.
public struct ModuleData: Codable, Equatable, Sendable {
    public var state: ModuleState
    public var memory: JSONValue

    public init(state: ModuleState = .init(), memory: JSONValue = .object([:])) {
        self.state = state
        self.memory = memory
    }
}

/// Something the host changed that a module's data may have to follow.
public enum ModuleChange: Codable, Equatable, Sendable {
    /// Its settings, pins or facet selections; the request holds the new ones.
    case configuration, pins, facetSelections
    /// Details the module fetched, by item ID.
    case details([String: JSONValue])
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
    public var data: ModuleData
    public var pins: [ModulePin]
    public var facetSelections: [String: [String]]
    /// The account the profile uses.
    public var expectedIdentity: ModuleIdentity?
    /// True until a refresh confirms the data this session, and again after one fails. A board drawn from such data
    /// must not say that anything is ready.
    public var isStale: Bool

    public init(
        instanceID: UUID, revision: UInt64, requestedAt: Date = .now, configuration: JSONValue = .object([:]),
        data: ModuleData = .init(), pins: [ModulePin] = [], facetSelections: [String: [String]] = [:],
        expectedIdentity: ModuleIdentity? = nil, isStale: Bool = false
    ) {
        self.instanceID = instanceID
        self.revision = revision
        self.requestedAt = requestedAt
        self.configuration = configuration
        self.data = data
        self.pins = pins
        self.facetSelections = facetSelections
        self.expectedIdentity = expectedIdentity
        self.isStale = isStale
    }
}

public struct ModuleRefreshResult: Codable, Equatable, Sendable {
    public var revision: UInt64
    public var data: ModuleData
    public var identity: ModuleIdentity?
    /// False when some data couldn't be read; the host keeps what it had for the rest.
    public var isComplete: Bool
    public var warning: String?
    public var refreshedAt: Date
    /// Items whose ID changed, by their old ID. Pins, dismissals and linked notes follow to the new one.
    public var movedItems: [String: ModulePin]

    public init(
        revision: UInt64, data: ModuleData, identity: ModuleIdentity? = nil, isComplete: Bool = true,
        warning: String? = nil, refreshedAt: Date = .now, movedItems: [String: ModulePin] = [:]
    ) {
        self.revision = revision
        self.data = data
        self.identity = identity
        self.isComplete = isComplete
        self.warning = warning
        self.refreshedAt = refreshedAt
        self.movedItems = movedItems
    }
}

public struct ModuleDetailsRequest: Codable, Equatable, Sendable {
    public var instanceID: UUID
    public var itemID: String
    public var configuration: JSONValue
    public var data: ModuleData
    /// The account the profile uses.
    public var expectedIdentity: ModuleIdentity?

    public init(
        instanceID: UUID, itemID: String, configuration: JSONValue = .object([:]), data: ModuleData = .init(),
        expectedIdentity: ModuleIdentity? = nil
    ) {
        self.instanceID = instanceID
        self.itemID = itemID
        self.configuration = configuration
        self.data = data
        self.expectedIdentity = expectedIdentity
    }
}

/// How something turned out, which the host shows as an icon and a color.
public enum DetailMark: String, Codable, Equatable, Sendable, CaseIterable {
    case success, failure, pending, neutral, unknown
}

/// One line of a card's details: a label, and at the end of the line a value or a date's age.
public struct DetailRow: Codable, Equatable, Sendable {
    public var label: String
    public var value: String?
    public var date: Date?
    /// Opens when the label is clicked.
    public var url: String?
    public var mark: DetailMark?

    public init(
        label: String, value: String? = nil, date: Date? = nil, url: String? = nil, mark: DetailMark? = nil
    ) {
        self.label = label
        self.value = value
        self.date = date
        self.url = url
        self.mark = mark
    }
}

/// Words someone wrote, such as the latest comment.
public struct DetailQuote: Codable, Equatable, Sendable {
    public var text: String
    public var author: String?
    public var date: Date?

    public init(_ text: String, author: String? = nil, date: Date? = nil) {
        self.text = text
        self.author = author
        self.date = date
    }
}

public struct DetailBlock: Codable, Equatable, Sendable {
    public var title: String?
    public var rows: [DetailRow]
    public var quote: DetailQuote?

    public init(title: String? = nil, rows: [DetailRow] = [], quote: DetailQuote? = nil) {
        self.title = title
        self.rows = rows
        self.quote = quote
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
    /// Shown while the section has no cards. Without it, the section hides then.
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

    public init(id: String, title: String, kind: Kind) {
        self.id = id
        self.title = title
        self.kind = kind
    }

    /// What the setting is until the person changes it; null for a path or an info line.
    public var defaultValue: JSONValue {
        switch kind {
        case .toggle(let value): .bool(value)
        case .choice(_, let value): .string(value)
        case .number(_, let value): .number(Double(value))
        case .path, .info: .null
        }
    }

    /// The value as this setting may hold it, with a number held to its range, or nil when it isn't one of its kind.
    public func accepted(_ value: JSONValue) -> JSONValue? {
        switch (kind, value) {
        case (.toggle, .bool), (.path, .string): value
        case (.choice(let options, _), .string(let option)): options.contains(option) ? value : nil
        case (.number(let range, _), .number(let number)) where number.isFinite:
            .number(min(Double(range.upperBound), max(Double(range.lowerBound), number.rounded(.towardZero))))
        default: nil
        }
    }

    /// The setting's value in a module's configuration, or its default when none that fits is saved.
    public func value(in configuration: JSONValue) -> JSONValue {
        guard case .object(let saved) = configuration, let value = saved[id].flatMap(accepted) else {
            return defaultValue
        }
        return value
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
    /// One line on what the module adds, shown beside its switch.
    public var summary: String
    /// An SF Symbol for the module, such as "cloud.sun". Without one, or with one the Mac doesn't have, it gets a
    /// puzzle piece.
    public var symbol: String
    /// What one item is called in the card's actions, such as "pull request".
    public var itemNoun: String
    public var refresh: RefreshPolicy
    public var sections: [ModuleSectionSpec]
    public var facets: [ModuleFacetSpec]
    public var settings: [ModuleSettingSpec]
    public var linkPatterns: [ModuleLinkPattern]
    public var reportsIdentity: Bool
    /// The module has a `details` function. Without it, a card that opens shows only what it came with.
    public var hasDetails: Bool

    public init(
        stateVersion: Int = 1, enableTitle: String, summary: String = "", symbol: String = "",
        itemNoun: String = "card", refresh: RefreshPolicy = .init(), sections: [ModuleSectionSpec],
        facets: [ModuleFacetSpec] = [], settings: [ModuleSettingSpec] = [],
        linkPatterns: [ModuleLinkPattern] = [], reportsIdentity: Bool = false, hasDetails: Bool = false
    ) {
        self.stateVersion = stateVersion
        self.enableTitle = enableTitle
        self.summary = summary
        self.symbol = symbol
        self.itemNoun = itemNoun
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
    /// Made with `AccessoryDescriptor.module(id:name:)`.
    var descriptor: AccessoryDescriptor { get }
    var manifest: ModuleManifest { get }
    /// Reads the module's source and returns its new data. The host then draws the board from it with `render`.
    func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult
    /// Draws the board from the request alone. The host calls it on the main thread, so it must be quick and can't
    /// use the network or files.
    func render(_ request: ModuleRequest) throws -> ModuleBoard
    /// The request's data once it follows `change`, as quick and as local as `render`.
    func apply(_ change: ModuleChange, to request: ModuleRequest) throws -> ModuleData
    /// Fetches one item's details. The host hands them back in a `details` change, to join whatever the data is then.
    func details(_ request: ModuleDetailsRequest) async throws -> JSONValue
}

extension StowModule {
    /// Data that follows nothing stays as it is.
    public func apply(_ change: ModuleChange, to request: ModuleRequest) throws -> ModuleData { request.data }

    public func details(_ request: ModuleDetailsRequest) async throws -> JSONValue { throw ModuleError.unsupported }

    /// A setting the manifest declares, as the person left it or at its default. Null for one it doesn't declare.
    public func setting(_ id: String, in request: ModuleRequest) -> JSONValue {
        manifest.settings.first { $0.id == id }?.value(in: request.configuration) ?? .null
    }
}
