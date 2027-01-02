import Foundation
import StowExtensionSDK

/// What a note is about: a pull request, a module's item, or a web page.
public enum NoteLink: Hashable, Sendable {
    case pullRequest(PullRequestReference)
    case moduleItem(ModuleItemLink)
    case web(WebLink)

    public var pullRequest: PullRequestReference? {
        if case .pullRequest(let reference) = self { reference } else { nil }
    }

    /// The page the link opens; a module item has none.
    public var url: URL? {
        switch self {
        case .pullRequest(let reference): reference.url
        case .moduleItem: nil
        case .web(let web): web.url
        }
    }

    /// The link as a note shows it.
    public var label: String {
        switch self {
        case .pullRequest(let reference): reference.displayName
        case .moduleItem(let item): item.title ?? item.itemID
        case .web(let web): web.displayName
        }
    }
}

extension NoteLink {
    /// A pull request link for a GitHub pull request's address, a web link for any other web address.
    public init?(address: String) {
        if let reference = PullRequestReference.parse(address) {
            self = .pullRequest(reference)
        } else if let web = WebLink(address.trimmingCharacters(in: .whitespacesAndNewlines)) {
            self = .web(web)
        } else {
            return nil
        }
    }
}

extension NoteLink {
    /// The link with its item's new ID, when the module moved the item.
    public func following(_ items: [String: ModulePin], in moduleID: String) -> NoteLink {
        guard let item, item.moduleID == moduleID, let moved = items[item.itemID] else { return self }
        switch self {
        case .pullRequest: return PullRequestReference(pin: moved).map(NoteLink.pullRequest) ?? self
        case .moduleItem(let link):
            return .moduleItem(ModuleItemLink(moduleID: moduleID, itemID: moved.itemID, title: link.title))
        case .web: return self
        }
    }
}

/// The note's text, a blank line, and the link's address, or its name when it has none.
public func textWithLink(_ markdown: String, link: NoteLink?) -> String {
    guard let link else { return markdown }
    let address = link.url?.absoluteString ?? link.label
    let text = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? address : "\(text)\n\n\(address)"
}

/// Whether `secret` is the note's text, alone or with a link's address after it as `textWithLink` adds it.
public func secretHolds(_ secret: String, text markdown: String) -> Bool {
    let text = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
    return secret == markdown || (!text.isEmpty && secret.hasPrefix("\(text)\n\n"))
}

/// An item a module shows, by the module's ID and the item's ID within it.
public struct ModuleItemLink: Codable, Hashable, Sendable {
    public var moduleID: String
    public var itemID: String
    public var title: String?

    public init(moduleID: String, itemID: String, title: String? = nil) {
        self.moduleID = moduleID
        self.itemID = itemID
        self.title = title
    }

    private enum CodingKeys: String, CodingKey { case moduleID, itemID, title }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        moduleID = try container.decode(String.self, forKey: .moduleID)
        itemID = try container.decode(String.self, forKey: .itemID)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        guard !moduleID.isEmpty, !itemID.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .itemID, in: container, debugDescription: "Empty ID")
        }
    }
}

/// An http or https address with a host and no user info, at most 2,048 bytes.
public struct WebLink: Codable, Hashable, Sendable {
    public static let maximumByteCount = 2048
    public let url: URL

    public init?(_ string: String) {
        guard string.utf8.count <= Self.maximumByteCount, let url = URL(string: string), url.isWebLink,
            url.user == nil, url.password == nil, url.absoluteString.utf8.count <= Self.maximumByteCount
        else { return nil }
        self.url = url
    }

    /// The host and path, without the scheme.
    public var displayName: String {
        let host = url.host ?? url.absoluteString
        return url.path.isEmpty || url.path == "/" ? host : host + url.path
    }

    private enum CodingKeys: String, CodingKey { case url }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let string = try container.decode(String.self, forKey: .url)
        guard let link = WebLink(string) else {
            throw DecodingError.dataCorruptedError(forKey: .url, in: container, debugDescription: "Not a web link")
        }
        self = link
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(url.absoluteString, forKey: .url)
    }
}

extension Note {
    private enum CodingKeys: String, CodingKey {
        case id, markdown, pullRequest, moduleItem, webLink, isDetached, isAlwaysOnTop, frame, color, createdAt
        case updatedAt, secure
    }

    /// The linked pull request. Setting nil clears only a pull request link.
    public var pullRequest: PullRequestReference? {
        get { link?.pullRequest }
        set {
            if let newValue {
                link = .pullRequest(newValue)
            } else if link?.pullRequest != nil {
                link = nil
            }
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        markdown = try container.decode(String.self, forKey: .markdown)
        isDetached = try container.decode(Bool.self, forKey: .isDetached)
        isAlwaysOnTop = try container.decode(Bool.self, forKey: .isAlwaysOnTop)
        frame = try container.decodeIfPresent(WindowFrame.self, forKey: .frame)
        // An unknown color reads as the theme's.
        color = try? container.decodeIfPresent(NoteColor.self, forKey: .color)
        // An unreadable secure note's details read as none; its text stays empty.
        secure = try? container.decodeIfPresent(SecureNote.self, forKey: .secure)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        // A malformed pull request rejects the note; a bad module item or web link drops only the link.
        if let reference = try container.decodeIfPresent(PullRequestReference.self, forKey: .pullRequest) {
            link = .pullRequest(reference)
        } else if let item = try? container.decodeIfPresent(ModuleItemLink.self, forKey: .moduleItem) {
            link = .moduleItem(item)
        } else if let web = try? container.decodeIfPresent(WebLink.self, forKey: .webLink) {
            link = .web(web)
        } else {
            link = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(markdown, forKey: .markdown)
        try container.encode(isDetached, forKey: .isDetached)
        try container.encode(isAlwaysOnTop, forKey: .isAlwaysOnTop)
        try container.encodeIfPresent(frame, forKey: .frame)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(secure, forKey: .secure)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        switch link {
        case .pullRequest(let reference): try container.encode(reference, forKey: .pullRequest)
        case .moduleItem(let item): try container.encode(item, forKey: .moduleItem)
        case .web(let web): try container.encode(web, forKey: .webLink)
        case nil: break
        }
    }
}
