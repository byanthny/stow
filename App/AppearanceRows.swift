import AppKit
import Observation
import StowCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: Appearance

extension SettingsCatalog {
    var appearance: [SettingsSection] {
        [
            SettingsSection(
                .appearance, title: "Theme",
                [
                    .control(
                        "appearance.preset", "Theme preset", keywords: "dark light mode graphite paper black white"
                    ) {
                        ThemePresetMenu(store: store)
                    },
                    SettingsEntry(
                        "appearance.colors", "Colors",
                        keywords: "background surface note text muted attention failure ready"
                    ) {
                        ThemeColors(store: store)
                    },
                    .control(
                        "appearance.backgroundOpacity", "Background opacity",
                        hint: store.theme.reduceTransparency
                            ? "Reduce Transparency is on in macOS. Your opacity preference is saved and backgrounds stay solid."
                            : "Only backgrounds become transparent; text stays clear.",
                        keywords: "transparency transparent translucent see through glass"
                    ) {
                        AppearanceSlider(
                            label: "Background opacity", value: store.appearance(\.backgroundOpacity), range: 0.2...1,
                            step: 0.01, format: .percent.precision(.fractionLength(0)))
                    },
                ]),
            SettingsSection(
                .appearance, title: "Text",
                [
                    fontEntry("Interface font", \.interfaceFontName, \.interfaceFontSize, sizes: 10...22),
                    fontEntry("Note font", \.editorFontName, \.editorFontSize, sizes: 10...32),
                    .control("appearance.lineHeight", "Line height", keywords: "note spacing leading") {
                        AppearanceSlider(
                            label: "Note line height", value: store.appearance(\.editorLineHeight), range: 1...2,
                            step: 0.05, format: .number.precision(.fractionLength(2)))
                    },
                ]),
            SettingsSection(.appearance, title: "Share a theme", sharingEntries),
        ]
    }

    private func fontEntry(
        _ title: String, _ name: WritableKeyPath<AppearanceSettings, String?>,
        _ size: WritableKeyPath<AppearanceSettings, Double>, sizes: ClosedRange<Double>
    ) -> SettingsEntry {
        .control("appearance.\(title)", title, keywords: "typeface text size bigger smaller") {
            AppearanceFontPicker(selection: store.appearance(name), label: title).frame(width: 190)
            let size = store.appearance(size)
            Stepper(value: size, in: sizes, step: 1) {
                Text(size.wrappedValue, format: .number.precision(.fractionLength(0)))
                    .monospacedDigit().frame(minWidth: 20, alignment: .trailing)
            }.fixedSize().accessibilityLabel("\(title) size")
        }
    }

    private var sharingEntries: [SettingsEntry] {
        let transfer = state.theme
        return [
            .control(
                "appearance.config", "Theme config",
                hint: "Small key = value configs are easy to paste and share in messages.",
                keywords: "copy edit paste text"
            ) {
                if transfer.showsCopied {
                    SettingsMessage(text: "Copied").accessibilityIdentifier("appearance.copied")
                }
                Button("Copy config") { transfer.copy() }.accessibilityIdentifier("appearance.copyConfig")
                Button("Edit config…") { transfer.edit() }.accessibilityIdentifier("appearance.editConfig")
            },
            .control(
                "appearance.file", "Theme file",
                hint: "Import and export .conf text files. JSON themes can be imported too.",
                keywords: "save load open"
            ) {
                Button("Import…") { transfer.importTheme() }.accessibilityIdentifier("appearance.import")
                Button("Export…") { transfer.exportTheme() }.accessibilityIdentifier("appearance.export")
            },
            .control("appearance.reset", "Reset appearance", keywords: "default restore") {
                Button("Reset") { store.replaceTheme(with: .default) }.help("Restore all default appearance settings")
                    .accessibilityLabel("Reset appearance")
            },
        ]
    }
}

extension AppStore {
    /// Applies a preset, an imported theme, or the defaults, asking first when that loses what was set by hand.
    func replaceTheme(
        with settings: AppearanceSettings, losing lost: String = "colors, fonts, and sizes",
        ask: (@MainActor () -> Bool)? = nil
    ) {
        guard mayReplaceTheme(with: settings, losing: lost, ask: ask) else { return }
        applyAppearance(settings)
    }

    /// Asks before `settings` replaces colors, fonts, or sizes set by hand. Text edited by hand asks only when it
    /// replaces most of them, as a pasted theme does.
    func mayReplaceTheme(
        with settings: AppearanceSettings, isEdit: Bool = false, losing lost: String = "colors, fonts, and sizes",
        ask: (@MainActor () -> Bool)? = nil
    ) -> Bool {
        let own = base.appearance.ownValues(replacedBy: settings)
        guard isEdit ? own.total > 1 && own.replaced * 2 > own.total : own.replaced > 0 else { return true }
        if let ask { return ask() }
        return StowAlert.run(
            "Replace your theme?",
            "The \(lost) you set aren’t kept. To save them first, cancel and choose Export… under Share a theme.",
            buttons: ["Replace", "Cancel"], appearance: theme.snapshot.appKitAppearance) == 0
    }

    /// One appearance setting, applied to every window as it changes.
    fileprivate func appearance<Value>(_ keyPath: WritableKeyPath<AppearanceSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.base.appearance[keyPath: keyPath] },
            set: { value in
                var updated = self.base.appearance
                updated[keyPath: keyPath] = value
                self.applyAppearance(updated)
            })
    }
}

/// Chooses a preset's colors, keeping the fonts and opacity.
private struct ThemePresetMenu: View {
    let store: AppStore
    @Environment(\.stowTheme) private var theme

    var body: some View {
        PullDownMenu(
            title: store.base.appearance.name,
            sections: [
                [
                    .init(title: "Stow · dark") { apply(.default) },
                    .init(title: "Graphite · dark") { apply(.graphite) },
                    .init(title: "Paper · light") { apply(.paper) },
                ]
            ], label: "Theme preset", font: theme.nsFont()
        ).fixedSize()
    }

    private func apply(_ preset: AppearanceSettings) {
        var updated = store.base.appearance
        updated.name = preset.name
        updated.colors = preset.colors
        updated.moduleColors = preset.moduleColors
        updated.colorScheme = preset.colorScheme
        store.replaceTheme(with: updated, losing: "colors")
    }
}

/// Each of the theme's colors, folded until someone wants them.
private struct ThemeColors: View {
    let store: AppStore

    var body: some View {
        DisclosureGroup("Colors") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                picker("Background", \.background)
                picker("Surface", \.surface)
                picker("Note", \.note)
                picker("Text", \.text)
                picker("Muted", \.muted)
                picker("Attention", \.amber)
                picker("Failure", \.red)
                picker("Ready", \.green)
            }.padding(.top, 8)
        }.settingsRowInsets()
    }

    private func picker(_ label: String, _ keyPath: WritableKeyPath<AppearanceColors, String>) -> some View {
        ColorPicker(
            label,
            selection: Binding(
                get: { Color(stowHex: store.base.appearance.colors[keyPath: keyPath]) },
                set: { color in
                    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                    var updated = store.base.appearance
                    updated.colors[keyPath: keyPath] =
                        RGBColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent).hex
                    updated.name = "Custom"
                    store.applyAppearance(updated)
                }), supportsOpacity: false)
    }
}

/// A slider with its value beside it.
private struct AppearanceSlider<Format: FormatStyle>: View
where Format.FormatInput == Double, Format.FormatOutput == String {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: Format

    var body: some View {
        Slider(value: $value, in: range, step: step).frame(width: 170).accessibilityLabel(label)
        Text(value, format: format).monospacedDigit().foregroundStyle(.stowMuted)
            .frame(minWidth: 34, alignment: .trailing)
    }
}

/// Copies, edits, imports and exports the theme for Settings → Appearance.
@MainActor @Observable
final class ThemeTransfer {
    /// Why the last one failed.
    var problem: String?
    var isEditing = false
    var draft = ThemeConfigDraft()
    private var copied: AppearanceSettings?
    @ObservationIgnored private let store: AppStore

    init(store: AppStore) { self.store = store }

    /// True until the appearance differs from the config last copied.
    var showsCopied: Bool { copied == store.base.appearance }

    func edit() {
        draft.begin(store.base.appearance)
        isEditing = true
    }

    func applyDraft() {
        if draft.apply(to: store) { isEditing = false }
    }

    func importTheme() {
        let panel = NSOpenPanel()
        panel.title = "Import Stow theme"
        panel.allowedContentTypes = [.stowConfig, .plainText, .json]
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try ThemeConfigTransfer.decode(ThemeConfigTransfer.read(url))
            store.replaceTheme(with: imported)
        } catch {
            problem = "Your current appearance has been kept. \(error.localizedDescription)"
        }
    }

    func exportTheme() {
        let panel = NSSavePanel()
        panel.title = "Export Stow theme"
        panel.allowedContentTypes = [.stowConfig]
        panel.allowsOtherFileTypes = true
        panel.nameFieldStringValue = "stow-theme.conf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try store.base.appearance.encodedConfig().write(to: url, atomically: true, encoding: .utf8) } catch {
            problem = "The theme could not be saved. \(error.localizedDescription)"
        }
    }

    func copy() {
        do {
            let settings = store.base.appearance
            let source = try settings.encodedConfig()
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.setString(source, forType: .string) else {
                problem = "The config could not be copied. Try again."
                return
            }
            copied = settings
        } catch {
            problem = "The config could not be copied. \(error.localizedDescription)"
        }
    }
}

extension View {
    /// Shows the theme config editor, and why a theme couldn't be read, copied or saved.
    func themeTransfer(_ transfer: ThemeTransfer) -> some View { modifier(ThemeTransferPresenter(transfer: transfer)) }
}

private struct ThemeTransferPresenter: ViewModifier {
    @Bindable var transfer: ThemeTransfer

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $transfer.isEditing) {
                ConfigEditor(
                    title: "Theme config",
                    hint:
                        "Paste a config from a message, edit the values, then apply. Cancel keeps your current appearance.",
                    id: "appearance.config", source: $transfer.draft.source, error: transfer.draft.error
                ) {
                    transfer.applyDraft()
                } cancel: {
                    transfer.isEditing = false
                }
            }
            .alert(
                "Theme error",
                isPresented: Binding(get: { transfer.problem != nil }, set: { if !$0 { transfer.problem = nil } })
            ) {
                Button("OK") { transfer.problem = nil }
            } message: {
                Text(transfer.problem ?? "The theme could not be read.")
            }
    }
}

@MainActor @Observable
final class ThemeConfigDraft {
    var source = ""
    private(set) var error: String?

    func begin(_ settings: AppearanceSettings) {
        do {
            source = try settings.encodedConfig()
            error = nil
        } catch {
            source = ""
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    func apply(to store: AppStore) -> Bool {
        do {
            let settings = try ThemeConfigTransfer.decode(Data(source.utf8))
            guard store.mayReplaceTheme(with: settings, isEdit: true) else { return false }
            guard store.applyAppearance(settings) else {
                throw AppearanceError.invalidValue("appearance settings")
            }
            error = nil
            return true
        } catch {
            self.error = "Your current appearance has been kept. \(error.localizedDescription)"
            return false
        }
    }
}

private struct AppearanceFontPicker: View {
    @Binding var selection: String?
    @Environment(\.stowTheme) private var theme
    let label: String
    @State private var showing = false
    @State private var search = ""
    private var selectedName: String {
        guard let selection else { return "System font" }
        return NSFont(name: selection, size: 13)?.displayName ?? "\(selection) (unavailable)"
    }
    private var filteredFonts: [String] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.fonts.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
    }
    private static let fonts = NSFontManager.shared.availableFonts.filter { !$0.hasPrefix(".") }.sorted {
        $0.localizedStandardCompare($1) == .orderedAscending
    }

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            HStack {
                Text(selectedName).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8))
            }.frame(maxWidth: .infinity)
        }
        .accessibilityLabel(label).accessibilityValue(selectedName)
        .popover(isPresented: $showing) {
            VStack(spacing: 8) {
                TextField("Search installed fonts", text: $search).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search installed fonts")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        fontRow("System font", value: nil)
                        ForEach(filteredFonts, id: \.self) { font in fontRow(font, value: font) }
                        if filteredFonts.isEmpty { Text("No matching fonts").foregroundStyle(.secondary).padding(8) }
                    }
                }
            }.padding(12).frame(width: 300, height: 320)
                .font(theme.font(size: 12))
                .preferredColorScheme(theme.colorScheme)
        }
    }

    private func fontRow(_ title: String, value: String?) -> some View {
        Button {
            selection = value
            showing = false
            search = ""
        } label: {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if selection == value { Image(systemName: "checkmark") }
            }.padding(.horizontal, 6).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}
