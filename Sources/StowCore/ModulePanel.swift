import Foundation

/// The faint background behind a module's sections on the board, mixed from the theme's background.
public struct ModulePanel: Equatable, Sendable {
    public let fill: String
    public let edge: String

    /// The repository hues, ordered so that neighbors look different.
    static let hues: [Double] = [212, 290, 190, 318, 262, 236]

    /// The panel for the module at `index` among the app's modules. Text and muted text stay readable on it.
    public init(at index: Int, colors: AppearanceColors) {
        guard let base = RGBColor(hex: colors.background), let text = RGBColor(hex: colors.text),
            let muted = RGBColor(hex: colors.muted)
        else {
            (fill, edge) = (colors.background, colors.background)
            return
        }
        let tint = RGBColor(
            hue: Self.hues[index % Self.hues.count], saturation: 0.6, lightness: base.luminance < 0.179 ? 0.7 : 0.4)
        fill = base.tinted(with: tint, upTo: 7, text: text, muted: muted).hex
        edge = base.mixed(with: tint, amount: 0.17).hex
    }
}
