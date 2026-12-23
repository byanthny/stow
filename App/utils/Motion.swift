import SwiftUI

/// How Stow moves things on screen.
enum Motion {
    /// The animation for expanding, collapsing and scrolling to a note, or none while Reduce Motion is on.
    static func animation(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : .smooth(duration: 0.2) }
}
