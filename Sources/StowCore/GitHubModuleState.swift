import Foundation
import StowExtensionSDK

/// The GitHub module's ID and its board sections.
public enum GitHubModuleID {
    public static let module = "org.stow.github"
    public static let needsYou = BoardLayout.Section.needsYou.rawValue
    public static let waiting = BoardLayout.Section.waiting.rawValue
    public static let merged = BoardLayout.Section.merged.rawValue
}

/// The GitHub module's saved state: its cards.
public struct GitHubModuleState: Codable, Equatable, Sendable {
    public static let version = 1
    public var pullRequests: [PullRequestSnapshot]

    public init(pullRequests: [PullRequestSnapshot] = []) { self.pullRequests = pullRequests }

    /// Reads the state the host saved. Empty state reads as no cards.
    public init(_ state: ModuleState) throws {
        if state.data == .object([:]) {
            self.init()
        } else if let cards = RecentCards.cards(in: state.data) {
            self.init(pullRequests: cards)
        } else {
            self = try state.data.decoded()
            RecentCards.remember(pullRequests, as: state.data)
        }
    }

    public var moduleState: ModuleState {
        get throws {
            if let data = RecentCards.data(of: pullRequests) { return ModuleState(version: Self.version, data: data) }
            let data = try JSONValue(encoding: self)
            RecentCards.remember(pullRequests, as: data)
            return ModuleState(version: Self.version, data: data)
        }
    }
}

/// What the GitHub module is asked to keep.
public struct GitHubModuleConfiguration: Equatable, Sendable {
    /// The settings' IDs.
    public enum Key: String { case path, keepsReviewed, keepTime, keepsOnlySelectedOwners }
    public var keepsReviewed: Bool
    public var keepTime: TerminalCardKeepTime
    /// Other owners' cards stay in memory and are never saved.
    public var keepsOnlySelectedOwners: Bool

    public init(
        keepsReviewed: Bool = false, keepTime: TerminalCardKeepTime = .default, keepsOnlySelectedOwners: Bool = false
    ) {
        self.keepsReviewed = keepsReviewed
        self.keepTime = keepTime
        self.keepsOnlySelectedOwners = keepsOnlySelectedOwners
    }

    /// Unreadable values fall back to the defaults.
    public init(_ value: JSONValue) {
        self.init()
        guard case .object(let object) = value else { return }
        func saved(_ key: Key) -> JSONValue? { object[key.rawValue] }
        if case .bool(let keeps)? = saved(.keepsReviewed) { keepsReviewed = keeps }
        if case .string(let name)? = saved(.keepTime) { keepTime = TerminalCardKeepTime(rawValue: name) ?? keepTime }
        if case .bool(let keeps)? = saved(.keepsOnlySelectedOwners) { keepsOnlySelectedOwners = keeps }
    }

    public var json: JSONValue {
        .object([
            Key.keepsReviewed.rawValue: .bool(keepsReviewed), Key.keepTime.rawValue: .string(keepTime.rawValue),
            Key.keepsOnlySelectedOwners.rawValue: .bool(keepsOnlySelectedOwners),
        ])
    }
}

extension PullRequestReference {
    /// A pin the host keeps for the GitHub module, carrying the reference with its spelling.
    public var modulePin: ModulePin {
        ModulePin(
            itemID: id,
            data: .object([
                "host": .string(host), "owner": .string(owner), "repository": .string(repository),
                "number": .number(Double(number)),
            ]))
    }

    /// The reference a GitHub pin carries, or nil when it carries none or another item's.
    public init?(pin: ModulePin) {
        guard let data = pin.data, let reference = try? data.decoded(as: Self.self),
            reference.id == pin.itemID
        else { return nil }
        self = reference
    }
}
