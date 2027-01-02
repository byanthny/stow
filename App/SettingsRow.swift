import SwiftUI

extension EnvironmentValues {
    /// The font of hints and messages. Rows read it in place of the theme, so changing a color redraws none of them.
    @Entry var settingsHintFont = Font.system(size: 11)
    /// Shown in place of a setting's hint while the setting can't be used.
    @Entry var settingsNotice: String?
}

/// A setting: its title with a hint under it, and its control on the right.
struct SettingsRow<Control: View>: View {
    private let title: String
    private let hint: String
    private let readsTitle: Bool
    private let control: Control
    @Environment(\.settingsHintFont) private var hintFont
    @Environment(\.settingsNotice) private var notice

    /// Without `readsTitle`, VoiceOver reads the title from the control alone.
    init(_ title: String, hint: String = "", readsTitle: Bool = true, @ViewBuilder control: () -> Control) {
        self.title = title
        self.hint = hint
        self.readsTitle = readsTitle
        self.control = control()
    }

    var body: some View {
        let hint = notice ?? hint
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fixedSize(horizontal: false, vertical: true).accessibilityHidden(!readsTitle)
                if !hint.isEmpty {
                    Text(hint).font(hintFont).foregroundStyle(.stowMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }.settingsRowInsets()
    }
}

/// A setting that is on or off. Clicking its text toggles it too.
struct SettingsToggle: View, Equatable {
    private let title: String
    private let hint: String
    /// The checkbox's identifier for UI automation.
    private let identifier: String
    private let isSwitch: Bool
    /// A value and not a binding, which would read the store here and redraw this row with every other setting.
    private let isOn: Bool
    private let set: @MainActor (Bool) -> Void
    /// Draws the row again after a click, so a checkbox whose change was refused goes back.
    @State private var clicks = 0
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: String, hint: String = "", identifier: String, isSwitch: Bool = false, isOn: Bool,
        set: @escaping @MainActor (Bool) -> Void
    ) {
        self.title = title
        self.hint = hint
        self.identifier = identifier
        self.isSwitch = isSwitch
        self.isOn = isOn
        self.set = set
    }

    nonisolated static func == (old: SettingsToggle, new: SettingsToggle) -> Bool {
        old.identifier == new.identifier && old.title == new.title && old.hint == new.hint
            && old.isSwitch == new.isSwitch && old.isOn == new.isOn
    }

    var body: some View {
        let _ = clicks
        // The checkbox carries the label for VoiceOver; the visible title is a click target only.
        SettingsRow(title, hint: hint, readsTitle: false) {
            if isSwitch {
                SettingsSwitch(title: title, identifier: identifier, isOn: isOn, clicks: clicks, set: change)
                    .controlSize(.small).fixedSize()
            } else {
                Toggle(title, isOn: Binding(get: { isOn }, set: { change(to: $0) })).labelsHidden()
                    .accessibilityIdentifier(identifier).toggleStyle(.checkbox)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if isEnabled { change(to: !isOn) } }
    }

    private func change(to value: Bool) {
        clicks += 1
        set(value)
    }
}

/// A switch named by its row. SwiftUI's own, with its label hidden, leaves assistive apps a second, unnamed one.
private struct SettingsSwitch: NSViewRepresentable {
    let title: String
    let identifier: String
    let isOn: Bool
    /// Updates the switch after every click, so one whose change was refused goes back.
    let clicks: Int
    let set: @MainActor (Bool) -> Void

    @MainActor final class Coordinator: NSObject {
        var set: @MainActor (Bool) -> Void
        init(set: @escaping @MainActor (Bool) -> Void) { self.set = set }
        @objc func change(_ sender: NSSwitch) { set(sender.state == .on) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(set: set) }

    func makeNSView(context: Context) -> NSSwitch {
        let control = NSSwitch()
        control.target = context.coordinator
        control.action = #selector(Coordinator.change)
        return control
    }

    func updateNSView(_ control: NSSwitch, context: Context) {
        context.coordinator.set = set
        control.state = isOn ? .on : .off
        control.isEnabled = context.environment.isEnabled
        control.setAccessibilityLabel(title)
        control.setAccessibilityIdentifier(identifier)
    }
}

/// What came of a change, under the setting that made it.
struct SettingsMessage: View {
    let text: String
    var color: StowColor = .stowMuted
    @Environment(\.settingsHintFont) private var font

    var body: some View {
        Text(text).font(font).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

/// Rows in one rounded box, like the board's cards, under an optional small heading.
struct SettingsGroup<Heading: View, Content: View>: View {
    @ViewBuilder let heading: Heading
    @ViewBuilder let rows: Content
    @Environment(\.settingsHintFont) private var font

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading.font(font.weight(.medium)).foregroundStyle(.stowMuted).padding(.leading, 2)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { rows }
                .background(.stowSurface, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.035)) }
        }
    }
}

/// The line between two rows of a box.
struct SettingsHairline: View {
    var body: some View { Divider().opacity(0.6).padding(.leading, 12) }
}

extension View {
    /// The space around each row in a settings box.
    func settingsRowInsets() -> some View {
        padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The space around what shows under a row.
    func settingsDetailInsets() -> some View {
        padding(.horizontal, 12).padding(.bottom, 9).frame(maxWidth: .infinity, alignment: .leading)
    }
}
