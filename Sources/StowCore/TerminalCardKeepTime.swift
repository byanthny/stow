import Foundation

/// How long an unpinned merged or closed card stays on the board, counted from when Stow first saw it so.
public enum TerminalCardKeepTime: String, Codable, CaseIterable, Sendable {
    case dontKeep, hour, day, week

    public static let `default` = TerminalCardKeepTime.day

    public var interval: TimeInterval {
        switch self {
        case .dontKeep: 0
        case .hour: 60 * 60
        case .day: 24 * 60 * 60
        case .week: 7 * 24 * 60 * 60
        }
    }
}
