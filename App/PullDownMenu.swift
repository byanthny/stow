import AppKit
import SwiftUI

/// The pull-down button, with insets removed when it covers a view beneath it.
final class PullDownButton: NSPopUpButton {
    var coversFrame = false
    override var alignmentRectInsets: NSEdgeInsets { coversFrame ? NSEdgeInsets() : super.alignmentRectInsets }
}

/// A pull-down menu button backed by `NSPopUpButton`.
///
/// SwiftUI's `Menu` gives assistive apps no press action, so the accessibility audit flags it. AppKit's pull-down
/// button supports both press and show-menu.
struct PullDownMenu: NSViewRepresentable {
    struct Item {
        let title: String
        /// Read when the menu is built.
        var state: NSControl.StateValue = .off
        /// A `#RRGGBB` color shown as a dot before the title.
        var swatch: String?
        /// Items shown in a submenu instead of running `action`.
        var submenu: [Item]?
        /// Shows `submenu` in place as a row of swatches, under a header with the title.
        var isPalette = false
        var action: @MainActor () -> Void = {}

        /// Every action in menu order, submenus included.
        static func actions(in items: [Item]) -> [@MainActor () -> Void] {
            items.flatMap { item in item.submenu.map(actions(in:)) ?? [item.action] }
        }
    }

    /// The button face: a title, or a symbol when `symbol` is set.
    var title = ""
    var symbol: String?
    /// Groups of items, separated by dividers.
    var sections: [[Item]] = []
    /// Groups of items built each time the menu opens, in place of `sections`.
    var provider: (@MainActor () -> [[Item]])?
    var label: String
    var identifier: String?
    /// The tooltip, when it differs from `label`.
    var toolTip: String?
    var help: String?
    var value: String?
    var tint: Color?
    var font: NSFont?
    /// A symbol face's size and weight, so it matches the icon buttons beside it.
    var symbolSize: CGFloat = 13
    var symbolWeight: NSFont.Weight = .regular
    /// A transparent button that fills the space SwiftUI offers, to sit over an icon.
    var covers = false

    func makeNSView(context: Context) -> PullDownButton {
        let button = PullDownButton(frame: .zero, pullsDown: true)
        button.coversFrame = covers
        button.isBordered = symbol == nil && !covers
        // Symbol faces drop the pull-down arrow.
        if symbol != nil || covers { (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow }
        button.contentTintColor = tint.map(NSColor.init)
        context.coordinator.shownTint = tint
        button.toolTip = toolTip ?? label
        button.setAccessibilityLabel(label)
        button.setAccessibilityIdentifier(identifier)
        if let help { button.setAccessibilityHelp(help) }
        if let value { button.setAccessibilityValue(value) }
        return button
    }

    /// Changes only what differs: each AppKit setter can post accessibility notifications to assistive apps.
    func updateNSView(_ button: PullDownButton, context: Context) {
        let coordinator = context.coordinator
        coordinator.provider = provider
        if provider == nil { coordinator.actions = Item.actions(in: sections.flatMap { $0 }) }
        let titles = [[title]] + sections.map { $0.map(\.title) }
        if coordinator.shownTitles != titles {
            coordinator.shownTitles = titles
            button.menu = menu(coordinator: coordinator)
        }
        if button.isEnabled != context.environment.isEnabled { button.isEnabled = context.environment.isEnabled }
        if let font, button.font != font { button.font = font }
        if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
        if button.toolTip != (toolTip ?? label) { button.toolTip = toolTip ?? label }
        if let value, button.accessibilityValue() as? String != value { button.setAccessibilityValue(value) }
        // The tint follows the profile's theme when its appearance changes.
        if coordinator.shownTint != tint {
            coordinator.shownTint = tint
            button.contentTintColor = tint.map(NSColor.init)
        }
    }

    /// A covering button fills the space over the icon that SwiftUI offers.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView button: PullDownButton, context: Context) -> CGSize? {
        covers ? proposal.replacingUnspecifiedDimensions(by: CGSize(width: 22, height: 22)) : nil
    }

    private func menu(coordinator: Coordinator) -> NSMenu {
        let menu = NSMenu()
        // A pull-down button draws its first item as the face and leaves it out of the open menu.
        let face = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        face.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: label) }?
            .withSymbolConfiguration(.init(pointSize: symbolSize, weight: symbolWeight))
        menu.addItem(face)
        if provider == nil { coordinator.fill(menu, with: sections) } else { menu.delegate = coordinator }
        return menu
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator: NSObject, NSMenuDelegate {
        var actions: [@MainActor () -> Void] = []
        var provider: (@MainActor () -> [[Item]])?
        var shownTitles: [[String]]?
        var shownTint: Color?

        /// Adds the sections' items after the face, with dividers between sections.
        func fill(_ menu: NSMenu, with sections: [[Item]]) {
            var index = 0
            for (number, section) in sections.enumerated() {
                if number > 0 { menu.addItem(.separator()) }
                add(section, to: menu, index: &index)
            }
        }

        /// Tags each item with its place in `actions`.
        private func add(_ items: [Item], to menu: NSMenu, index: inout Int, inPalette: Bool = false) {
            for item in items {
                let entry = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                entry.state = item.state
                if inPalette {
                    entry.image = item.swatch.map { Self.swatchImage($0, size: 16) } ?? Self.noSwatchImage(item.title)
                    entry.toolTip = item.title
                } else {
                    entry.image = item.swatch.map { Self.swatchImage($0, size: 12) }
                }
                if let submenu = item.submenu {
                    let children = NSMenu(title: item.title)
                    if item.isPalette {
                        children.presentationStyle = .palette
                        children.selectionMode = .selectOne
                        menu.addItem(.sectionHeader(title: item.title))
                    }
                    add(submenu, to: children, index: &index, inPalette: item.isPalette)
                    entry.submenu = children
                } else {
                    entry.action = #selector(runItem(_:))
                    entry.target = self
                    entry.tag = index
                    index += 1
                }
                menu.addItem(entry)
            }
        }

        /// A filled circle in `hex`, outlined so pale colors show on a light menu.
        private static func swatchImage(_ hex: String, size: CGFloat) -> NSImage {
            let color = NSColor(Color(stowHex: hex))
            let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
                let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
                color.setFill()
                circle.fill()
                NSColor.black.withAlphaComponent(0.25).setStroke()
                circle.lineWidth = 0.5
                circle.stroke()
                return true
            }
            return image
        }

        /// A slashed circle for a palette item without a color, in the menu's text color.
        private static func noSwatchImage(_ title: String) -> NSImage? {
            NSImage(systemSymbolName: "circle.slash", accessibilityDescription: title)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        }

        /// Rebuilds the menu as it opens, so it lists things as they are now.
        func menuNeedsUpdate(_ menu: NSMenu) {
            guard let provider else { return }
            while menu.items.count > 1 { menu.removeItem(at: 1) }
            let sections = provider()
            actions = Item.actions(in: sections.flatMap { $0 })
            fill(menu, with: sections)
        }

        /// The menu has no key equivalents, so key presses never need it rebuilt.
        func menuHasKeyEquivalent(
            _ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
            action: UnsafeMutablePointer<Selector?>
        ) -> Bool { false }

        /// Not `perform(_:)`: a selector by that name resolves to NSObject's `performSelector:`, which would treat
        /// the menu item as a selector and run nothing.
        @objc func runItem(_ sender: NSMenuItem) {
            guard actions.indices.contains(sender.tag) else { return }
            actions[sender.tag]()
        }
    }
}
