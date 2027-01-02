import AppKit
import Observation
import StowCore
import SwiftUI

/// An immutable copy of one store's appearance. Views read it from the environment.
struct StowTheme: Equatable, Sendable {
    var settings: AppearanceSettings
    var reduceTransparency: Bool

    var colorScheme: ColorScheme { settings.colorScheme == .dark ? .dark : .light }
    var effectiveBackgroundOpacity: Double { reduceTransparency ? 1 : settings.backgroundOpacity }
    var isDark: Bool { settings.colorScheme == .dark }

    func font(size: CGFloat = 13, weight: Font.Weight = .regular) -> Font {
        let adjustedSize = max(8, size + settings.interfaceFontSize - 13)
        if let name = settings.interfaceFontName, NSFont(name: name, size: adjustedSize) != nil {
            return .custom(name, fixedSize: adjustedSize).weight(weight)
        }
        return .system(size: adjustedSize, weight: weight)
    }

    /// The AppKit counterpart of `font(size:weight:)`, for AppKit controls inside SwiftUI views.
    func nsFont(size: CGFloat = 13) -> NSFont {
        let adjustedSize = max(8, size + settings.interfaceFontSize - 13)
        return settings.interfaceFontName.flatMap { NSFont(name: $0, size: adjustedSize) }
            ?? .systemFont(ofSize: adjustedSize)
    }

    func color(_ role: StowColor.Role) -> Color {
        let colors = settings.colors
        switch role {
        case .background: return Color(stowHex: colors.background).opacity(effectiveBackgroundOpacity)
        case .surface: return Color(stowHex: colors.surface).opacity(effectiveBackgroundOpacity)
        case .note: return Color(stowHex: colors.note).opacity(effectiveBackgroundOpacity)
        case .text: return Color(stowHex: colors.text)
        case .muted: return Color(stowHex: colors.muted)
        case .amber: return Color(stowHex: colors.amber)
        case .red: return Color(stowHex: colors.red)
        case .green: return Color(stowHex: colors.green)
        case .purple: return Color(stowHex: settings.purple)
        }
    }

    /// A board note's background, or a detached note's, with the note's own color mixed in.
    func noteBackground(_ color: NoteColor?, detached: Bool = false) -> Color {
        Color(stowHex: noteFill(color, detached: detached)).opacity(effectiveBackgroundOpacity)
    }

    private func noteFill(_ color: NoteColor?, detached: Bool) -> String {
        let colors = settings.colors
        let base = detached ? colors.background : colors.note
        return color?.mixed(into: base, text: colors.text, muted: colors.muted, isDark: isDark) ?? base
    }

    /// This theme for a note's text: on a colored note, muted text stays readable.
    func onNote(_ color: NoteColor?, detached: Bool = false) -> StowTheme {
        guard color != nil else { return self }
        var theme = self
        theme.settings.colors.muted = NoteColor.readableMuted(
            settings.colors.muted, on: noteFill(color, detached: detached), text: settings.colors.text)
        return theme
    }

    /// The colors of a module's panel and the cards on it: the ones chosen for it, or mixed from the theme.
    @MainActor func panel(of moduleID: String) -> ModulePanel {
        ModulePanel(
            at: AppStore.moduleIDs.firstIndex(of: moduleID) ?? 0, colors: settings.colors,
            chosen: settings.moduleColors[moduleID])
    }

    /// This theme for views on `panel`: their cards and notes take its colors.
    func on(_ panel: ModulePanel?) -> StowTheme {
        guard let panel else { return self }
        var theme = self
        theme.settings.colors.surface = panel.card
        theme.settings.colors.note = panel.note
        return theme
    }

    var textNSColor: NSColor { NSColor(Color(stowHex: settings.colors.text)) }
    var appKitAppearance: NSAppearance? { NSAppearance(named: isDark ? .darkAqua : .aqua) }
}

extension EnvironmentValues {
    @Entry var stowTheme = StowTheme(settings: .default, reduceTransparency: false)
}

/// A theme color resolved from the environment of the view that uses it.
struct StowColor: ShapeStyle {
    enum Role: Sendable { case background, surface, note, text, muted, amber, red, green, purple }
    let role: Role

    func resolve(in environment: EnvironmentValues) -> Color { environment.stowTheme.color(role) }
}

extension ShapeStyle where Self == StowColor {
    static var stowBackground: StowColor { StowColor(role: .background) }
    static var stowSurface: StowColor { StowColor(role: .surface) }
    static var stowNote: StowColor { StowColor(role: .note) }
    static var stowText: StowColor { StowColor(role: .text) }
    static var stowMuted: StowColor { StowColor(role: .muted) }
    static var stowAmber: StowColor { StowColor(role: .amber) }
    static var stowRed: StowColor { StowColor(role: .red) }
    static var stowGreen: StowColor { StowColor(role: .green) }
    static var stowPurple: StowColor { StowColor(role: .purple) }
}

/// One per store: windows of different stores never share a theme.
@MainActor @Observable final class ThemeController {
    private(set) var settings = AppearanceSettings.default
    private(set) var reduceTransparency: Bool
    @ObservationIgnored private let readsReduceTransparency: @MainActor () -> Bool
    @ObservationIgnored nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?

    /// `readsReduceTransparency` reads the system setting; tests replace it.
    init(
        readsReduceTransparency: @escaping @MainActor () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
    ) {
        self.readsReduceTransparency = readsReduceTransparency
        reduceTransparency = readsReduceTransparency()
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reduceTransparency = self.readsReduceTransparency()
            }
        }
    }

    deinit {
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
    }

    var snapshot: StowTheme { StowTheme(settings: settings, reduceTransparency: reduceTransparency) }

    func apply(_ settings: AppearanceSettings) {
        guard (try? settings.validated()) != nil else { return }
        self.settings = settings
    }
}

/// Injects the store's current theme; reading `snapshot` here re-renders the window when it changes.
private struct ThemedBy: ViewModifier {
    let theme: ThemeController
    func body(content: Content) -> some View { content.environment(\.stowTheme, theme.snapshot) }
}

extension View {
    func themed(by theme: ThemeController) -> some View { modifier(ThemedBy(theme: theme)) }
}

extension Color {
    /// A `#RRGGBB` theme value as an opaque sRGB color.
    init(stowHex value: String) {
        let rgb = RGBColor(hex: value) ?? RGBColor(red: 0, green: 0, blue: 0)
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
    }
}

struct QuietIconButton: View {
    let symbol: String
    let label: String
    /// Tall glyphs such as pins look larger than their neighbors at the same size, so they draw smaller.
    var scale: Image.Scale = .medium
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).imageScale(scale).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.stowMuted)
        .help(label).accessibilityLabel(label)
    }
}
