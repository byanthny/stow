import Foundation

/// A note's own color, mixed into the theme's colors. A note without one uses the theme's.
public enum NoteColor: String, Codable, CaseIterable, Sendable {
    case yellow, orange, pink, purple, blue, green

    public var title: String { rawValue.capitalized }

    /// The color mixed into the theme.
    var tint: RGBColor {
        switch self {
        case .yellow: RGBColor(red: 0.949, green: 0.788, blue: 0.298)
        case .orange: RGBColor(red: 0.949, green: 0.600, blue: 0.290)
        case .pink: RGBColor(red: 0.922, green: 0.478, blue: 0.694)
        case .purple: RGBColor(red: 0.655, green: 0.545, blue: 0.980)
        case .blue: RGBColor(red: 0.353, green: 0.663, blue: 0.902)
        case .green: RGBColor(red: 0.435, green: 0.812, blue: 0.592)
        }
    }

    /// The color as a swatch, for menus.
    public var swatch: String { tint.hex }

    /// `background` with this color mixed in as far as text keeps 4.5:1 and muted text 3:1, or what it had.
    public func mixed(into background: String, text: String, muted: String, isDark: Bool) -> String {
        guard let base = RGBColor(hex: background), let text = RGBColor(hex: text), let muted = RGBColor(hex: muted)
        else { return background }
        return base.tinted(with: tint, upTo: isDark ? 30 : 45, text: text, muted: muted).hex
    }

    /// `muted` moved toward `text` until it keeps 4.5:1 on `background`, or as much as `text` has there.
    public static func readableMuted(_ muted: String, on background: String, text: String) -> String {
        guard let base = RGBColor(hex: background), let text = RGBColor(hex: text), let muted = RGBColor(hex: muted)
        else { return muted }
        let floor = min(4.5, base.contrast(with: text))
        for step in 0...100 {
            let candidate = muted.mixed(with: text, amount: Double(step) / 100).rounded
            if base.contrast(with: candidate) >= floor { return candidate.hex }
        }
        return text.hex
    }
}

extension RGBColor {
    /// This color moved `amount` of the way, from 0 to 1, toward `other`.
    func mixed(with other: RGBColor, amount: Double) -> RGBColor {
        RGBColor(
            red: red + (other.red - red) * amount, green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount)
    }

    /// This background with up to `percent` of `tint` mixed in, as far as text keeps 4.5:1 and muted text 3:1, or
    /// what it had.
    func tinted(with tint: RGBColor, upTo percent: Int, text: RGBColor, muted: RGBColor) -> RGBColor {
        let textFloor = min(4.5, contrast(with: text))
        let mutedFloor = min(3, contrast(with: muted))
        for step in stride(from: percent, to: 0, by: -1) {
            let candidate = mixed(with: tint, amount: Double(step) / 100).rounded
            if candidate.contrast(with: text) >= textFloor, candidate.contrast(with: muted) >= mutedFloor {
                return candidate
            }
        }
        return self
    }
}
