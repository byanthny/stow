import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static var stowConfig: UTType { UTType(filenameExtension: "conf", conformingTo: .plainText) ?? .plainText }
}

/// A sheet to paste or edit a config in, which stays open while the config has a mistake.
struct ConfigEditor: View {
    let title: String
    let hint: String
    /// Starts the identifiers of what's in the sheet, for UI automation.
    let id: String
    @Binding var source: String
    let error: String?
    /// What applying the text would change, when it says.
    var changes: String?
    /// What to look at before applying.
    var warning: String?
    @Environment(\.stowTheme) private var theme
    var apply: () -> Void
    var cancel: () -> Void
    @FocusState private var sourceFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(theme.font(size: 16, weight: .semibold))
            Text(hint).font(theme.font(size: 11)).foregroundStyle(.stowMuted)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $source)
                .font(.system(size: 12, design: .monospaced))
                .disableAutocorrection(true)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.stowSurface, in: RoundedRectangle(cornerRadius: 8))
                .focused($sourceFocused)
                .accessibilityLabel("\(title) source")
                .accessibilityIdentifier("\(id).source")
            if let error {
                Text(error).font(theme.font(size: 11)).foregroundStyle(.stowRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(id).error")
            }
            if let changes {
                Text(changes).font(theme.font(size: 11)).foregroundStyle(.stowMuted)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("\(id).changes")
            }
            if let warning {
                Text(warning).font(theme.font(size: 11)).foregroundStyle(.stowAmber)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("\(id).warning")
            }
            HStack {
                Text("UTF-8 text · maximum 1 MB").font(theme.font(size: 10)).foregroundStyle(.stowMuted)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Apply", action: apply).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("\(id).apply")
            }
        }
        .padding(20)
        .frame(
            minWidth: 520, idealWidth: 640, maxWidth: .infinity,
            minHeight: 420, idealHeight: 560, maxHeight: .infinity
        )
        .background(.stowBackground)
        .background(ResizableSheet())
        .foregroundStyle(.stowText)
        .preferredColorScheme(theme.colorScheme)
        .onAppear { sourceFocused = true }
    }
}

private struct ResizableSheet: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { SizingView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class SizingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.styleMask.insert(.resizable)
            window?.contentMinSize = NSSize(width: 520, height: 420)
        }
    }
}
