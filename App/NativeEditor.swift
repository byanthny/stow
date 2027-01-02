import AppKit
import StowCore
import SwiftUI
import os

extension NSAttributedString.Key {
    /// A web link in a note's text, opened with ⌘-click or the context menu.
    static let noteLink = NSAttributedString.Key("StowNoteLink")
    /// A task-list item's box, as an `NSNumber` that is true when ticked.
    static let checklistBox = NSAttributedString.Key("StowChecklistBox")
    /// The color a box draws in.
    static let checklistTint = NSAttributedString.Key("StowChecklistTint")
}

struct NativeEditor: NSViewRepresentable {
    @Binding var text: String
    @Environment(\.isEnabled) private var isEnabled
    var shouldFocus = false
    var focusRequestID: UUID
    /// The note the text belongs to, for the Note menu.
    var noteID: UUID?
    var accessibilityID = "note.source"
    var accessibilityLabel = "Note text"
    var appearance: AppearanceSettings
    /// Task-list lines show boxes to tick.
    var showsChecklists = false
    /// When set, the editor fits its text within this range and scrolls past it; otherwise it fills its space.
    var fitsText: ClosedRange<CGFloat>?
    /// Told when the text gains or loses focus.
    var onEditingChange: ((Bool) -> Void)?

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NoteScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        let editor = NoteTextView()
        editor.isEditable = isEnabled
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 4, height: 8)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = context.coordinator
        editor.textLayoutManager?.delegate = editor.fragments
        editor.showsChecklists = showsChecklists
        editor.onFocusChange = { [weak coordinator = context.coordinator, weak editor] focused in
            guard let coordinator, let editor else { return }
            coordinator.editingChanged(focused, in: editor)
        }
        editor.setAccessibilityIdentifier(accessibilityID)
        editor.setAccessibilityLabel(accessibilityLabel)
        editor.noteID = noteID
        editor.string = text
        Self.applyAppearance(appearance, to: editor)
        context.coordinator.appliedAppearance = appearance
        context.coordinator.appliedChecklists = showsChecklists
        context.coordinator.watchEdits(of: editor)
        context.coordinator.restyle(editor, everything: true)
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NoteTextView else { return }
        editor.isEditable = isEnabled
        editor.showsChecklists = showsChecklists
        if editor.accessibilityLabel() != accessibilityLabel { editor.setAccessibilityLabel(accessibilityLabel) }
        context.coordinator.parent = self
        // An undo the store hasn't heard about yet keeps the editor's text until it catches up.
        let sourceChanged = !context.coordinator.hasUnreportedEdit && editor.string != text
        if sourceChanged {
            Self.replaceText(of: editor, with: text)
        }
        let coordinator = context.coordinator
        if sourceChanged || coordinator.appliedAppearance != appearance
            || coordinator.appliedChecklists != showsChecklists
        {
            Self.applyAppearance(appearance, to: editor)
            coordinator.appliedAppearance = appearance
            coordinator.appliedChecklists = showsChecklists
            coordinator.restyle(editor, everything: true)
            coordinator.markHandled()
        }
        if shouldFocus && context.coordinator.focusedRequestID != focusRequestID {
            let request = focusRequestID
            DispatchQueue.main.async {
                guard context.coordinator.parent.shouldFocus,
                    context.coordinator.parent.focusRequestID == request,
                    let window = editor.window
                else { return }
                window.makeFirstResponder(editor)
                context.coordinator.focusedRequestID = request
            }
        }

    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let fitsText, let editor = scroll.documentView as? NSTextView else { return nil }
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? scroll.frame.width
        guard width > 0 else { return nil }
        let height = context.coordinator.textHeight(of: editor, width: width, limit: fitsText.upperBound)
        return CGSize(width: width, height: min(max(height, fitsText.lowerBound), fitsText.upperBound))
    }

    /// Whether a note can hold `text` once `replacement` takes the place of `range`.
    static func fits(_ replacement: String, in text: NSString, replacing range: NSRange) -> Bool {
        let limit = MarkdownTransfer.maximumNoteByteCount
        // A UTF-16 unit takes at most three bytes in UTF-8.
        if text.length * 3 + replacement.utf8.count <= limit { return true }
        let kept = (text as String).utf8.count - text.substring(with: range).utf8.count
        return kept + replacement.utf8.count <= limit
    }

    /// Shows text that changed outside the editor. Undo steps for the old text go, as their places no longer match.
    static func replaceText(of editor: NSTextView, with text: String) {
        let selection = editor.selectedRange()
        editor.string = text
        editor.setSelectedRange(NSRange(location: min(selection.location, (text as NSString).length), length: 0))
        forgetUndo(of: editor)
    }

    private static func forgetUndo(of editor: NSTextView) {
        guard let undo = editor.undoManager else { return }
        undo.removeAllActions(withTarget: editor)
        if let storage = editor.textStorage { undo.removeAllActions(withTarget: storage) }
    }

    /// The height `editor` needs for its text at `width`, measured on a copy and no further than `limit`.
    static func textHeight(of editor: NSTextView, width: CGFloat, limit: CGFloat) -> CGFloat {
        guard let source = editor.textStorage else { return 0 }
        let inset = editor.textContainerInset
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: max(width - inset.width * 2, 1), height: 0))
        container.lineFragmentPadding = editor.textContainer?.lineFragmentPadding ?? 5
        layout.textContainer = container
        content.attributedString = NSAttributedString(attributedString: source)
        var height: CGFloat = 0
        layout.enumerateTextLayoutFragments(
            from: layout.documentRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]
        ) { fragment in
            height = fragment.layoutFragmentFrame.maxY
            return height < limit
        }
        return height.rounded(.up) + inset.height * 2
    }

    static func applyAppearance(_ appearance: AppearanceSettings, to editor: NSTextView) {
        let font = editorFont(appearance)
        let textColor = NSColor(Color(stowHex: appearance.colors.text))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = appearance.editorLineHeight
        editor.font = font
        editor.textColor = textColor
        editor.insertionPointColor = textColor
        editor.defaultParagraphStyle = paragraph
        editor.typingAttributes = [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph]
        editor.textStorage?.addAttribute(
            .paragraphStyle, value: paragraph,
            range: NSRange(location: 0, length: editor.textStorage?.length ?? 0))
    }

    /// Styles the note's Markdown in `range`, or all of it, without changing its text.
    static func styleMarkdown(
        in editor: NSTextView, appearance: AppearanceSettings, spans: [MarkdownStyle.Span]? = nil,
        range: NSRange? = nil
    ) {
        // Restyling while an input method is composing would disturb it; the composed text arrives as an edit later.
        guard let storage = editor.textStorage, !editor.hasMarkedText() else { return }
        let base = editorFont(appearance)
        let text = NSColor(Color(stowHex: appearance.colors.text))
        let muted = NSColor(Color(stowHex: appearance.colors.muted))
        let whole = range ?? NSRange(location: 0, length: storage.length)
        let parsed = spans ?? MarkdownStyle.spans(in: storage.string)
        let title = parsed.first { $0.kind == .title }?.range
        let spans = parsed.compactMap { span -> MarkdownStyle.Span? in
            let visible = NSIntersectionRange(span.range, whole)
            return visible.length > 0 ? MarkdownStyle.Span(kind: span.kind, range: visible) : nil
        }
        storage.beginEditing()
        storage.addAttributes([.font: base, .foregroundColor: text], range: whole)
        for key in styleKeys { storage.removeAttribute(key, range: whole) }
        // Line fonts, then emphasis, then code on top.
        for span in spans {
            switch span.kind {
            case .title:
                storage.addAttribute(.font, value: scaled(base, by: titleScale, weight: .semibold), range: span.range)
            case .heading(let level):
                let heading = headingScales[min(level, headingScales.count) - 1]
                let scale = max(heading, span.range == title ? titleScale : 1)
                storage.addAttribute(.font, value: scaled(base, by: scale, weight: .bold), range: span.range)
            case .bold, .italic, .strikethrough, .code, .link, .quote, .marker, .checkbox, .checked: break
            }
        }
        for span in spans {
            switch span.kind {
            case .bold: addTrait(.boldFontMask, in: storage, range: span.range)
            case .italic: addTrait(.italicFontMask, in: storage, range: span.range)
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
            case .quote, .marker: storage.addAttribute(.foregroundColor, value: muted, range: span.range)
            case .link(let url):
                storage.addAttributes(
                    [
                        .underlineStyle: NSUnderlineStyle.single.rawValue, .noteLink: url,
                        .toolTip: "⌘-click to open \(url.absoluteString)",
                    ], range: span.range)
            case .checkbox(let checked):
                // The brackets keep their width under the box the layout fragment draws.
                storage.addAttributes(
                    [
                        .foregroundColor: NSColor.clear, .checklistBox: NSNumber(value: checked),
                        .checklistTint: checked ? muted : text,
                    ], range: span.range)
            case .checked:
                storage.addAttributes(
                    [.foregroundColor: muted, .strikethroughStyle: NSUnderlineStyle.single.rawValue],
                    range: span.range)
            case .title, .heading, .code: break
            }
        }
        let code = NSFont.monospacedSystemFont(ofSize: CGFloat(appearance.editorFontSize) * 0.94, weight: .regular)
        let background = text.withAlphaComponent(0.08)
        for span in spans where span.kind == .code {
            storage.addAttributes([.font: code, .backgroundColor: background], range: span.range)
        }
        storage.endEditing()
        // Typing starts as plain text, and the next pass styles it for where it lands.
        editor.typingAttributes[.font] = base
        editor.typingAttributes[.foregroundColor] = text
        for key in styleKeys { editor.typingAttributes[key] = nil }
    }

    /// Attributes the styling pass sets on parts of the text, cleared before each pass.
    private static let styleKeys: [NSAttributedString.Key] = [
        .backgroundColor, .strikethroughStyle, .underlineStyle, .obliqueness, .strokeWidth, .noteLink, .toolTip,
        .checklistBox, .checklistTint,
    ]
    private static let titleScale: CGFloat = 1.3
    private static let headingScales: [CGFloat] = [1.3, 1.18, 1.08, 1, 1, 1]

    /// `base` at `scale` times its size. The system font takes `weight`; other fonts take their bold face.
    private static func scaled(_ base: NSFont, by scale: CGFloat, weight: NSFont.Weight) -> NSFont {
        let size = (base.pointSize * scale).rounded()
        if base.familyName == NSFont.systemFont(ofSize: size).familyName {
            return .systemFont(ofSize: size, weight: weight)
        }
        let manager = NSFontManager.shared
        return manager.convert(manager.convert(base, toSize: size), toHaveTrait: .boldFontMask)
    }

    /// Makes every font in `range` bold or italic. A font without that face gets a slant or a heavier stroke.
    private static func addTrait(_ trait: NSFontTraitMask, in storage: NSTextStorage, range: NSRange) {
        let manager = NSFontManager.shared
        storage.enumerateAttribute(.font, in: range) { value, run, _ in
            guard let font = value as? NSFont else { return }
            let converted = manager.convert(font, toHaveTrait: trait)
            storage.addAttribute(.font, value: converted, range: run)
            guard !manager.traits(of: converted).contains(trait) else { return }
            if trait == .italicFontMask {
                storage.addAttribute(.obliqueness, value: 0.2, range: run)
            } else {
                storage.addAttribute(.strokeWidth, value: -3.0, range: run)
            }
        }
    }

    private static func editorFont(_ appearance: AppearanceSettings) -> NSFont {
        appearance.editorFontName.flatMap { NSFont(name: $0, size: appearance.editorFontSize) }
            ?? .systemFont(ofSize: appearance.editorFontSize)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.stopWatchingClicks()
        NotificationCenter.default.removeObserver(coordinator)
        // An editor that's gone takes its undo history with it, such as text just made secure.
        if let editor = scroll.documentView as? NSTextView { forgetUndo(of: editor) }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeEditor
        var focusedRequestID: UUID?
        var appliedAppearance: AppearanceSettings?
        var appliedChecklists = false
        private var clickMonitor: Any?
        /// The board note being edited, while its window is watched.
        private weak var watchedEditor: NSTextView?
        /// A focus change the note hasn't heard about yet.
        private var reportedEditing: Bool?
        private var waitsForRelease = false
        /// The spans last styled, and the length of the text they were parsed from.
        private var styledSpans: [MarkdownStyle.Span] = []
        private var styledLength = 0
        /// Text edits since the last restyle.
        private var edits: [(range: NSRange, delta: Int)] = []
        /// Counts changes to the text and its attributes.
        private var textVersion = 0
        /// `textVersion` when the last text change was handled.
        private var reportedVersion = 0
        /// `textVersion` at the last edit to the characters.
        private var editedVersion = 0
        private weak var watchedText: NSTextView?
        /// Heights measured for `measuredLayout`, by width and limit.
        private var heights: [HeightKey: CGFloat] = [:]
        private var measuredLayout: MeasuredLayout?
        /// Measures the text's height on a copy; tests replace it.
        var measureHeight: @MainActor (NSTextView, CGFloat, CGFloat) -> CGFloat = NativeEditor.textHeight
        init(_ parent: NativeEditor) { self.parent = parent }

        private struct HeightKey: Hashable {
            var width: CGFloat
            var limit: CGFloat
        }

        private struct MeasuredLayout: Equatable {
            var textVersion: Int
            var inset: NSSize
            var padding: CGFloat
        }

        /// The height `editor`'s text needs at `width`, up to `limit`, measured again only after a change.
        func textHeight(of editor: NSTextView, width: CGFloat, limit: CGFloat) -> CGFloat {
            let layout = MeasuredLayout(
                textVersion: textVersion, inset: editor.textContainerInset,
                padding: editor.textContainer?.lineFragmentPadding ?? 5)
            if layout != measuredLayout || heights.count >= 8 {
                heights = [:]
                measuredLayout = layout
            }
            let key = HeightKey(width: width, limit: limit)
            if let height = heights[key] { return height }
            let height = measureHeight(editor, width, limit)
            heights[key] = height
            return height
        }

        /// Return on a list item starts the next one; Return on an empty one ends the list.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), textView.selectedRange().length == 0
            else { return false }
            if textView.hasMarkedText() {
                // Marked text after the caret is an inline prediction, which Return drops; any other is being typed.
                let marked = textView.markedRange()
                guard marked.location == textView.selectedRange().location else { return false }
                textView.inputContext?.discardMarkedText()
                if textView.hasMarkedText() { textView.insertText("", replacementRange: textView.markedRange()) }
            }
            guard let action = MarkdownList.returnAction(in: textView.string, at: textView.selectedRange().location)
            else { return false }
            switch action {
            case .insert(let text): textView.insertText(text, replacementRange: textView.selectedRange())
            case .end(let range): textView.insertText("", replacementRange: range)
            }
            return true
        }

        /// Any link the text view finds itself opens only if it's a web link.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)) { AppStore.openLink(url) }
            return true
        }

        func watchEdits(of editor: NSTextView) {
            watchedText = editor
            NotificationCenter.default.addObserver(
                self, selector: #selector(textStorageEdited(_:)), name: NSTextStorage.didProcessEditingNotification,
                object: editor.textStorage)
        }

        @objc private func textStorageEdited(_ notification: Notification) {
            textVersion &+= 1
            guard let storage = notification.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters)
            else { return }
            edits.append((storage.editedRange, storage.changeInLength))
            editedVersion = textVersion
            // Undo and redo edit the text without telling the delegate, so they catch up once the edit is done.
            let version = textVersion
            DispatchQueue.main.async { [weak self] in self?.catchUp(after: version) }
        }

        /// The text as it is now needs no catching up.
        func markHandled() { reportedVersion = textVersion }

        /// The text changed after the last change the note was told about.
        var hasUnreportedEdit: Bool { reportedVersion < editedVersion }

        /// Handles an edit `textDidChange` never reported.
        private func catchUp(after version: Int) {
            guard reportedVersion < version, let editor = watchedText, !editor.hasMarkedText() else { return }
            changed(editor)
        }

        /// Restyles the lines a single edit changed, or the whole text.
        func restyle(_ editor: NSTextView, everything: Bool) {
            guard let storage = editor.textStorage, !editor.hasMarkedText() else { return }
            let spans = MarkdownStyle.spans(in: storage.string, checklists: parent.showsChecklists)
            var range: NSRange?
            if !everything, edits.count == 1, let edit = edits.first, styledLength == storage.length - edit.delta {
                range = MarkdownStyle.changedRange(
                    from: styledSpans, to: spans, in: storage.string as NSString, edited: edit.range, delta: edit.delta)
            }
            NativeEditor.styleMarkdown(in: editor, appearance: parent.appearance, spans: spans, range: range)
            styledSpans = spans
            styledLength = storage.length
            edits = []
        }

        func textView(
            _ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString replacement: String?
        ) -> Bool {
            let fits = NativeEditor.fits(replacement ?? "", in: textView.string as NSString, replacing: range)
            if !fits { DispatchQueue.main.async { StowAlert.noteTooLarge() } }
            return fits
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            changed(editor)
        }

        private func changed(_ editor: NSTextView) {
            reportedVersion = textVersion
            restyle(editor, everything: false)
            // A note that fits its text measures itself again.
            if parent.fitsText != nil { editor.enclosingScrollView?.invalidateIntrinsicContentSize() }
            if parent.text != editor.string { parent.text = editor.string }
        }

        /// While a board note is being edited, a click anywhere else in its window ends the editing.
        func editingChanged(_ editing: Bool, in editor: NSTextView) {
            if editing && parent.fitsText != nil { watchClicks(around: editor) } else { stopWatchingClicks() }
            report(editing)
        }

        /// With another window or app in front, a board note shrinks but keeps its cursor, and grows again on return.
        @objc private func windowKeyChanged(_ notification: Notification) {
            guard let editor = watchedEditor, editor.window?.firstResponder === editor else { return }
            report(notification.name == NSWindow.didBecomeKeyNotification)
        }

        private func report(_ editing: Bool) {
            reportedEditing = editing
            guard !waitsForRelease else { return }
            waitsForRelease = true
            // Reports after SwiftUI finishes updating its views.
            DispatchQueue.main.async { [weak self] in self?.reportWhenReleased() }
        }

        /// Tells the note once no mouse button is held, so nothing resizes under the pointer mid-click.
        private func reportWhenReleased() {
            // Polls until the mouse button is up.
            guard NSEvent.pressedMouseButtons == 0 else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.reportWhenReleased() }
                return
            }
            waitsForRelease = false
            guard let editing = reportedEditing else { return }
            reportedEditing = nil
            parent.onEditingChange?(editing)
        }

        private func watchClicks(around editor: NSTextView) {
            guard clickMonitor == nil else { return }
            watchedEditor = editor
            for name in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(windowKeyChanged(_:)), name: name, object: editor.window)
            }
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak editor] event in
                // Ends editing unless the window would send the click to the note's own views.
                if let editor, let window = editor.window, event.window === window, window.firstResponder === editor,
                    let scroll = editor.enclosingScrollView,
                    window.contentView?.hitTest(event.locationInWindow)?.isDescendant(of: scroll) != true
                {
                    window.makeFirstResponder(nil)
                }
                return event
            }
        }

        func stopWatchingClicks() {
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
            for name in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification] {
                NotificationCenter.default.removeObserver(self, name: name, object: nil)
            }
            watchedEditor = nil
        }
    }
}

/// A note's text. ⌘-click on a link, or Open link in its context menu, opens it; a plain click edits as usual.
final class NoteTextView: NSTextView {
    /// The note this text belongs to.
    var noteID: UUID?
    /// Told when the text gains or loses focus.
    var onFocusChange: ((Bool) -> Void)?
    /// A click on a task-list box ticks it, and the Checklist commands work.
    var showsChecklists = false {
        didSet { fragments.drawsBoxes = showsChecklists }
    }
    /// Gives paragraphs that draw boxes while checklists are on.
    let fragments = ChecklistFragments()

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocusChange?(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocusChange?(false) }
        return resigned
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let url = link(at: event) {
            AppStore.openLink(url)
            return
        }
        if showsChecklists, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
            let box = checklistBox(at: convert(event.locationInWindow, from: nil))
        {
            toggleBox(box)
            return
        }
        super.mouseDown(with: event)
    }

    /// Typing `]` to close a box writes a standard `- [ ] ` with its space, while checklists are on.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typed = (string as? String) ?? (string as? NSAttributedString)?.string
        let selection = selectedRange()
        if showsChecklists, let typed, !hasMarkedText(), selection.length == 0,
            replacementRange.location == NSNotFound || NSEqualRanges(replacementRange, selection),
            let edit = Checklist.typingEdit(in: self.string, at: selection.location, typing: typed)
        {
            if !edit.replacement.isEmpty || edit.range.length > 0 {
                super.insertText(edit.replacement, replacementRange: edit.range)
            }
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    /// The task-list box whose brackets lie under `point`, in this view's coordinates.
    func checklistBox(at point: NSPoint) -> NSRange? {
        guard let storage = textStorage else { return nil }
        let index = characterIndexForInsertion(at: point)
        let whole = NSRange(location: 0, length: storage.length)
        for candidate in [index, index - 1] where candidate >= 0 && candidate < storage.length {
            var range = NSRange()
            if storage.attribute(.checklistBox, at: candidate, longestEffectiveRange: &range, in: whole) != nil,
                text(in: range, contains: point)
            {
                return range
            }
        }
        return nil
    }

    /// Ticks or clears the box at `range` as an edit, so undo and saving treat it like typing.
    func toggleBox(_ range: NSRange) {
        let source = string as NSString
        guard NSMaxRange(range) <= source.length, range.length == 3 else { return }
        replace(range, with: source.character(at: range.location + 1) == 0x20 ? "[x]" : "[ ]")
    }

    /// Edit → Checklist: turns the selected lines into task-list items or back.
    @objc func toggleChecklist(_ sender: Any?) {
        perform(Checklist.toggledLines(in: string, selection: selectedRange()))
    }

    /// Edit → Mark as Checked: ticks the selected items, or clears them when all are ticked.
    @objc func toggleChecked(_ sender: Any?) {
        perform(Checklist.toggledChecks(in: string, selection: selectedRange()))
    }

    /// Edit → Open link: opens the link the cursor is in.
    @objc func openLinkAtCursor(_ sender: Any?) {
        if let url = linkAtCursor { AppStore.openLink(url) }
    }

    /// The link the cursor is in or right after.
    var linkAtCursor: URL? {
        guard let storage = textStorage else { return nil }
        let cursor = selectedRange().location
        for index in [cursor, cursor - 1] where index >= 0 && index < storage.length {
            if let url = storage.attribute(.noteLink, at: index, effectiveRange: nil) as? URL { return url }
        }
        return nil
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(openLinkAtCursor(_:)) { return linkAtCursor != nil }
        if item.action == #selector(toggleChecklist(_:)) || item.action == #selector(toggleChecked(_:)) {
            return showsChecklists && isEditable
        }
        return super.validateUserInterfaceItem(item)
    }

    private func perform(_ edit: Checklist.Edit?) {
        guard let edit else { return NSSound.beep() }
        replace(edit.range, with: edit.replacement, selection: edit.selection)
    }

    private func replace(_ range: NSRange, with replacement: String, selection: NSRange? = nil) {
        guard isEditable, !hasMarkedText(), shouldChangeText(in: range, replacementString: replacement) else { return }
        breakUndoCoalescing()
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        breakUndoCoalescing()
        if let selection { setSelectedRange(selection) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard let url = link(at: event) else { return menu }
        let open = NSMenuItem(title: "Open link", action: #selector(openLinkItem(_:)), keyEquivalent: "")
        open.target = self
        open.representedObject = url
        let result = menu ?? NSMenu()
        result.insertItem(open, at: 0)
        result.insertItem(.separator(), at: 1)
        return result
    }

    @objc private func openLinkItem(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { AppStore.openLink(url) }
    }

    private func link(at event: NSEvent) -> URL? {
        link(at: convert(event.locationInWindow, from: nil))
    }

    /// The link whose laid-out text lies under `point`, in this view's coordinates.
    func link(at point: NSPoint) -> URL? {
        guard let storage = textStorage else { return nil }
        let index = characterIndexForInsertion(at: point)
        let whole = NSRange(location: 0, length: storage.length)
        // The nearest insertion point lies on either side of the character under the point.
        for candidate in [index, index - 1] where candidate >= 0 && candidate < storage.length {
            var range = NSRange()
            if let url = storage.attribute(.noteLink, at: candidate, longestEffectiveRange: &range, in: whole) as? URL,
                text(in: range, contains: point)
            {
                return url
            }
        }
        return nil
    }

    /// Whether `point`, in this view's coordinates, lies on the text of `range`, measured by TextKit 2's layout.
    private func text(in range: NSRange, contains point: NSPoint) -> Bool {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
            let start = content.location(content.documentRange.location, offsetBy: range.location),
            let end = content.location(start, offsetBy: range.length),
            let textRange = NSTextRange(location: start, end: end)
        else { return false }
        let origin = textContainerOrigin
        let target = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        layout.ensureLayout(for: textRange)
        var contains = false
        layout.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, segment, _, _ in
            contains = segment.contains(target)
            return !contains
        }
        return contains
    }
}

/// A note editor's scroll view; when the note grows as you type, the board scrolls to keep the cursor in view.
final class NoteScrollView: NSScrollView {
    override func setFrameSize(_ newSize: NSSize) {
        let grew = newSize.height > frame.height + 0.5
        super.setFrameSize(newSize)
        guard grew, let editor = documentView, window?.firstResponder === editor else { return }
        // The board finishes laying out the taller note first.
        DispatchQueue.main.async { [weak self] in self?.revealCursor() }
    }

    func revealCursor() {
        guard let editor = documentView as? NSTextView, window?.firstResponder === editor,
            let cursor = Self.cursorFrame(in: editor)
        else { return }
        // Scrolls the enclosing board, if there is one, with a little room around the line.
        let frame = convert(cursor, from: editor)
        scrollToVisible(NSRect(x: frame.minX, y: frame.minY, width: 1, height: frame.height).insetBy(dx: 0, dy: -8))
    }

    /// The insertion point's frame in `editor`'s coordinates, from TextKit 2's layout.
    static func cursorFrame(in editor: NSTextView) -> NSRect? {
        guard let layout = editor.textLayoutManager, let content = layout.textContentManager,
            let location = content.location(
                content.documentRange.location, offsetBy: editor.selectedRange().location)
        else { return nil }
        let cursor = NSTextRange(location: location)
        layout.ensureLayout(for: cursor)
        var frame: NSRect?
        layout.enumerateTextSegments(in: cursor, type: .selection, options: [.rangeNotRequired]) { _, segment, _, _ in
            frame = segment
            return false
        }
        let origin = editor.textContainerOrigin
        return frame.map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }
}

/// The text layout's delegate, which TextKit may call off the main thread.
final class ChecklistFragments: NSObject, NSTextLayoutManagerDelegate, Sendable {
    private let isOn = OSAllocatedUnfairLock(initialState: false)
    var drawsBoxes: Bool {
        get { isOn.withLock { $0 } }
        set { isOn.withLock { $0 = newValue } }
    }

    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
        in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        drawsBoxes
            ? ChecklistLayoutFragment(textElement: textElement, range: textElement.elementRange)
            : NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
    }
}

/// A paragraph that draws a box over each task-list item's brackets.
final class ChecklistLayoutFragment: NSTextLayoutFragment {
    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let paragraph = textElement as? NSTextParagraph else { return }
        let string = paragraph.attributedString
        string.enumerateAttribute(.checklistBox, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            guard let checked = (value as? NSNumber)?.boolValue,
                let line = textLineFragments.first(where: { NSLocationInRange(range.location, $0.characterRange) })
            else { return }
            let font =
                string.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 13)
            let tint =
                string.attribute(.checklistTint, at: range.location, effectiveRange: nil) as? NSColor ?? .labelColor
            let start = line.locationForCharacter(at: range.location).x
            let end = line.locationForCharacter(at: NSMaxRange(range)).x
            let side = min(max(end - start, 6), font.capHeight * 1.3)
            let bounds = line.typographicBounds
            let baseline = point.y + bounds.minY + line.glyphOrigin.y
            let box = CGRect(
                x: point.x + bounds.minX + (start + end - side) / 2, y: baseline - (font.capHeight + side) / 2,
                width: side, height: side)
            Self.drawBox(in: box, checked: checked, tint: tint, context: context)
        }
    }

    /// An outlined box, or a filled one with its check cut out so the note shows through.
    static func drawBox(in rect: CGRect, checked: Bool, tint: NSColor, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let outline = CGPath(
            roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: rect.width * 0.22,
            cornerHeight: rect.height * 0.22, transform: nil)
        context.addPath(outline)
        guard checked else {
            context.setStrokeColor(tint.cgColor)
            context.setLineWidth(1.1)
            context.strokePath()
            return
        }
        context.setFillColor(tint.cgColor)
        context.fillPath()
        context.setBlendMode(.clear)
        context.setLineWidth(max(1.2, rect.width * 0.14))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: rect.minX + rect.width * 0.26, y: rect.minY + rect.height * 0.53))
        context.addLine(to: CGPoint(x: rect.minX + rect.width * 0.43, y: rect.minY + rect.height * 0.70))
        context.addLine(to: CGPoint(x: rect.minX + rect.width * 0.75, y: rect.minY + rect.height * 0.32))
        context.strokePath()
    }
}
