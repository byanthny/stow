import Foundation

/// Colors chosen for one module's panel and the cards on it. Stow mixes the ones left nil from the theme.
public struct ModuleColors: Codable, Equatable, Sendable {
    public var panel: String?
    public var cards: String?

    public init(panel: String? = nil, cards: String? = nil) {
        self.panel = panel
        self.cards = cards
    }

    var isEmpty: Bool { panel == nil && cards == nil }

    /// Whether a theme can hold colors under `id`: a config line must read it back as it was written.
    static func isValidID(_ id: String) -> Bool {
        (1...200).contains(id.utf8.count) && id.trimmingCharacters(in: .whitespacesAndNewlines) == id
            && id.rangeOfCharacter(from: unusable) == nil
    }

    private static let unusable = CharacterSet(charactersIn: "=").union(.controlCharacters).union(.newlines)
}

/// The background behind a module's sections on the board, and the cards and notes on it.
public struct ModulePanel: Equatable, Sendable {
    public let fill: String
    public let edge: String
    public let card: String
    public let note: String

    /// The repository hues, ordered so that neighbors look different.
    static let hues: [Double] = [212, 290, 190, 318, 262, 236]

    /// The panel for the module at `index` among the app's modules. Colors nobody chose are mixed from the theme, and
    /// text and muted text stay readable on them.
    public init(at index: Int, colors: AppearanceColors, chosen: ModuleColors? = nil) {
        guard let base = RGBColor(hex: colors.background), let surface = RGBColor(hex: colors.surface),
            let plain = RGBColor(hex: colors.note), let text = RGBColor(hex: colors.text),
            let muted = RGBColor(hex: colors.muted)
        else {
            (fill, edge, card, note) = (colors.background, colors.background, colors.surface, colors.note)
            return
        }
        let panel: RGBColor
        if let picked = chosen?.panel.flatMap(RGBColor.init(hex:)) {
            panel = picked
            edge = picked.mixed(with: text, amount: 0.1).hex
        } else {
            let tint = RGBColor(
                hue: Self.hues[index % Self.hues.count], saturation: 0.6, lightness: base.luminance < 0.179 ? 0.7 : 0.4)
            panel = base.tinted(with: tint, upTo: 7, text: text, muted: muted)
            edge = base.mixed(with: tint, amount: 0.17).hex
        }
        fill = panel.hex
        // Cards stand out from their panel as much as the theme's cards do from the board, and notes from cards.
        let raised = panel.shifted(from: base, to: surface).rounded
        let cards =
            chosen?.cards.flatMap(RGBColor.init(hex:))
            ?? surface.tinted(with: raised, upTo: 100, text: text, muted: muted)
        card = cards.hex
        let onCard = cards.shifted(from: surface, to: plain).rounded
        note = plain.tinted(with: onCard, upTo: 100, text: text, muted: muted).hex
    }
}

extension RGBColor {
    /// This color moved by the difference between two others.
    fileprivate func shifted(from start: RGBColor, to end: RGBColor) -> RGBColor {
        RGBColor(
            red: red + end.red - start.red, green: green + end.green - start.green, blue: blue + end.blue - start.blue)
    }
}
