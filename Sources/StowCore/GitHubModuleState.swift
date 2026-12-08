import Foundation
import StowExtensionSDK

/// The GitHub module's saved state: its cards.
public struct GitHubModuleState: Codable, Equatable, Sendable {
    public static let version = 1
    public var pullRequests: [PullRequestSnapshot]

    public init(pullRequests: [PullRequestSnapshot] = []) { self.pullRequests = pullRequests }

    /// Reads the state the host saved. Empty state reads as no cards.
    public init(_ state: ModuleState) throws {
        if state.data == .object([:]) {
            self.init()
        } else {
            self = try ModuleJSON.decode(Self.self, from: state.data)
        }
    }

    public var moduleState: ModuleState {
        get throws { ModuleState(version: Self.version, data: try ModuleJSON.value(of: self)) }
    }
}

/// What the GitHub module is asked to do on each refresh.
public struct GitHubModuleConfiguration: Codable, Equatable, Sendable {
    public var keepsReviewed: Bool
    public var keepTime: TerminalCardKeepTime

    public init(keepsReviewed: Bool = false, keepTime: TerminalCardKeepTime = .default) {
        self.keepsReviewed = keepsReviewed
        self.keepTime = keepTime
    }

    /// Unreadable values fall back to the defaults.
    public init(_ value: JSONValue) {
        guard case .object(let object) = value else {
            self.init()
            return
        }
        var configuration = Self()
        if case .bool(let keeps)? = object["keepsReviewed"] { configuration.keepsReviewed = keeps }
        if case .string(let name)? = object["keepTime"], let keepTime = TerminalCardKeepTime(rawValue: name) {
            configuration.keepTime = keepTime
        }
        self = configuration
    }

    public var json: JSONValue { .object(["keepsReviewed": .bool(keepsReviewed), "keepTime": .string(keepTime.rawValue)]) }
}

extension PullRequestReference {
    /// A pin the host keeps for the GitHub module, carrying the reference with its spelling.
    public var modulePin: ModulePin {
        get throws { ModulePin(itemID: id, data: try ModuleJSON.value(of: self)) }
    }

    /// The reference a GitHub pin carries, or nil when it carries none or another item's.
    public init?(pin: ModulePin) {
        guard let data = pin.data, let reference = try? ModuleJSON.decode(Self.self, from: data), reference.id == pin.itemID
        else { return nil }
        self = reference
    }
}

/// Converts between typed values and the plain JSON modules exchange. Dates keep their full precision.
public enum ModuleJSON {
    public static func value<T: Encodable>(of value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    public static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(value))
    }
}
