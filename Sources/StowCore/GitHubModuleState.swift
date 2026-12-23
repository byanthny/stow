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
        } else {
            self = try ModuleJSON.decode(Self.self, from: state.data)
        }
    }

    public var moduleState: ModuleState {
        get throws { ModuleState(version: Self.version, data: try ModuleJSON.value(of: self)) }
    }
}

/// What the GitHub module is asked to keep.
public struct GitHubModuleConfiguration: Equatable, Sendable {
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
        if case .bool(let keeps)? = object["keepsReviewed"] { keepsReviewed = keeps }
        if case .string(let name)? = object["keepTime"] { keepTime = TerminalCardKeepTime(rawValue: name) ?? keepTime }
        if case .bool(let keeps)? = object["keepsOnlySelectedOwners"] { keepsOnlySelectedOwners = keeps }
    }

    public var json: JSONValue {
        .object([
            "keepsReviewed": .bool(keepsReviewed), "keepTime": .string(keepTime.rawValue),
            "keepsOnlySelectedOwners": .bool(keepsOnlySelectedOwners),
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
        guard let data = pin.data, let reference = try? ModuleJSON.decode(Self.self, from: data),
            reference.id == pin.itemID
        else { return nil }
        self = reference
    }
}

/// Converts between typed values and the plain JSON modules exchange. Dates keep their full precision.
public enum ModuleJSON {
    public static func value<T: Encodable>(of value: T) throws -> JSONValue {
        // JSONSerialization reads a long list of cards several times faster than decoding JSONValue does.
        jsonValue(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed))
    }

    private static func jsonValue(_ object: Any) -> JSONValue {
        switch object {
        case let object as [String: Any]: .object(object.mapValues(jsonValue))
        case let array as [Any]: .array(array.map(jsonValue))
        case let string as String: .string(string)
        case let number as NSNumber:
            CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.doubleValue)
        default: .null
        }
    }

    public static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(value))
    }
}
