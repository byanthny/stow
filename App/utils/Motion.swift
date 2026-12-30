import SwiftUI

/// How Stow moves things on screen.
enum Motion {
    /// The animation for expanding, collapsing and scrolling to a note, or none while Reduce Motion is on.
    static func animation(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : .smooth(duration: 0.2) }
}

extension EnvironmentValues {
    /// Turns Stow's animations off as Reduce Motion does, so hosted tests see final layouts at once.
    @Entry var motionDisabled = false
}

/// The animation a view uses for Stow's motion: nil while Reduce Motion or `motionDisabled` is on.
@propertyWrapper struct StowMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionDisabled) private var disabled

    var wrappedValue: Animation? { Motion.animation(reduceMotion: reduceMotion || disabled) }
}
