import StowCore
import StowExtensionSDK
import SwiftUI

/// One module's card. Its body reads only the values it is given, never the store.
struct ModuleCardView: View {
    let store: AppStore
    @Environment(\.stowTheme) private var theme
    let item: BoardCard
    let isExpanded: Bool
    let isLoading: Bool
    /// The badge's count and what's new, when there is something to show.
    let badge: BadgeSummary?
    /// What the card's actions call it, such as "pull request".
    let noun: String
    /// Where the card comes from, such as "GitHub".
    let source: String
    /// The module fetches details when a card opens, so none means they couldn't be had.
    let fetchesDetails: Bool
    @StowMotion private var motion
    private var card: ModuleCard { item.card }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 7) {
                if card.link == nil {
                    heading
                } else {
                    Button {
                        store.openCard(item)
                    } label: {
                        heading
                    }.buttonStyle(.plain).help("Open \(noun)")
                }
                // The card's actions sit beside its expand button, one click away.
                if card.actions.pin {
                    CardIconButton(
                        symbol: item.isPinned ? "pin.fill" : "pin", label: "\(item.isPinned ? "Unpin" : "Pin") \(noun)",
                        identifier: "card.pin", scale: .small
                    ) { store.togglePin(item) }
                }
                if card.actions.addNote {
                    CardIconButton(symbol: "square.and.pencil", label: "Add personal note", identifier: "card.addNote")
                    {
                        store.addNote(to: item)
                    }
                }
                if card.actions.dismiss {
                    CardIconButton(symbol: "xmark", label: "Dismiss \(noun)", identifier: "card.dismiss") {
                        store.dismiss(item.id)
                    }
                }
                if card.hasDetails {
                    let label = "\(isExpanded ? "Collapse" : "Expand") \(noun)"
                    Button(action: toggleDetails) {
                        Image(systemName: "chevron.down").font(theme.font(size: 9, weight: .medium))
                            .rotationEffect(.degrees(isExpanded ? 180 : 0)).frame(width: 18, height: 22)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.stowMuted)
                        .accessibilityLabel(label).help(label).accessibilityIdentifier("card.details")
                }
            }
            // The state on one line and the indicator on the next.
            if card.hasDetails {
                Button(action: toggleDetails) { statusLine }.buttonStyle(.plain)
                    .accessibilityHint(isExpanded ? "Hides details" : "Shows details")
            } else {
                statusLine
            }
            if let indicator = card.indicator {
                HStack(spacing: 3) {
                    if let tone = indicator.tone { IndicatorIcon(tone: tone) }
                    Text(verbatim: indicator.label)
                }.font(theme.font(size: 10)).foregroundStyle(.stowMuted).lineLimit(1)
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ModuleCardDetails(
                        card: card, isLoading: isLoading, fetchesDetails: fetchesDetails, clock: store.clock)
                }
            }
        }.padding(12).background(.stowSurface, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                switch card.outline {
                case .success: RoundedRectangle(cornerRadius: 9).strokeBorder(.stowGreen)
                case .done: RoundedRectangle(cornerRadius: 9).strokeBorder(.stowPurple)
                case nil: RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.035))
                }
            }
            .contextMenu {
                if card.actions.pin { Button(item.isPinned ? "Unpin" : "Pin") { store.togglePin(item) } }
                if card.actions.addNote { Button("Add personal note") { store.addNote(to: item) } }
                if card.actions.dismiss { Button("Dismiss") { store.dismiss(item.id) } }
            }
            .modifier(ReadAsOne(isOn: !hasControls, title: card.title))
    }

    private var hasControls: Bool {
        card.link != nil || card.hasDetails || card.actions.pin || card.actions.addNote || card.actions.dismiss
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !card.eyebrow.isEmpty {
                eyebrow.font(theme.font(size: 10, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            }
            Text(verbatim: card.title).font(theme.font(size: 12, weight: .medium)).foregroundStyle(.stowText)
                .multilineTextAlignment(.leading).lineLimit(3)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var eyebrow: Text {
        let accent = card.accentKey.map {
            Color(stowHex: RepositoryColor.hex(forKey: $0, onSurface: theme.settings.colors.surface))
        }
        return card.eyebrow.reduce(Text(verbatim: "")) { line, run in
            switch run.style {
            case .plain: line + Text(verbatim: run.text).foregroundStyle(.stowText)
            case .accent: line + Text(verbatim: run.text).foregroundStyle(accent ?? theme.color(.text))
            case .muted: line + Text(verbatim: run.text).font(theme.font(size: 10)).foregroundStyle(.stowMuted)
            }
        }
    }

    private func toggleDetails() {
        withAnimation(motion) { store.toggleDetails(item.id) }
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            if let headline = card.status?.headline {
                Text(verbatim: headline).font(theme.font(size: 11))
                    .foregroundStyle(toneColor(card.status?.tone ?? .neutral))
            }
            ForEach(card.status?.notes ?? [], id: \.self) { note in
                Text(verbatim: note).font(theme.font(size: 10)).foregroundStyle(.stowMuted)
            }
            Spacer(minLength: 0)
            activity
        }.lineLimit(1).contentShape(Rectangle())
    }

    /// When the item last changed, kept current each minute, and a clock when Stow couldn't refresh it.
    private var activity: some View {
        HStack(spacing: 3) {
            if card.isStale {
                Image(systemName: "clock").accessibilityLabel("Not refreshed")
                    .help("Stow couldn't refresh this card, so it shows what \(source) said last time.")
            }
            if let badge {
                // The dot's shape marks new additions, not its color alone.
                HStack(spacing: 2) {
                    Image(systemName: badge.newCount > 0 ? "bubble.left.fill" : "bubble.left")
                    if badge.count > 0 { Text(verbatim: "\(badge.count)") }
                    if badge.newCount > 0 { Circle().fill(.stowAmber).frame(width: 5, height: 5) }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(badge.accessibilityLabel)
                .help(badge.accessibilityLabel).padding(.trailing, 3)
            }
            if let timestamp = card.timestamp {
                MinuteAge(clock: store.clock) { now in
                    Text(verbatim: "\(timestamp.label) \(timestamp.date.shortAge(relativeTo: now))")
                }
            }
        }
        .font(theme.font(size: 10)).foregroundStyle(.stowMuted)
    }
}

/// Reads a card without controls as one element.
private struct ReadAsOne: ViewModifier {
    let isOn: Bool
    /// Names the card's group of controls otherwise.
    let title: String

    func body(content: Content) -> some View {
        if isOn {
            content.accessibilityElement(children: .combine).accessibilityIdentifier("module.card")
        } else {
            content.accessibilityElement(children: .contain).accessibilityLabel(title)
        }
    }
}

/// What an open card shows: its details, or that there are none, then its facts and further links.
private struct ModuleCardDetails: View {
    let card: ModuleCard
    let isLoading: Bool
    let fetchesDetails: Bool
    let clock: MinuteClock
    @Environment(\.stowTheme) private var theme

    var body: some View {
        Divider().overlay(.white.opacity(0.03)).padding(.vertical, 2)
        if isLoading { ProgressView().controlSize(.small).accessibilityLabel("Loading details") }
        if let details = card.details {
            ForEach(Array(details.blocks.enumerated()), id: \.offset) { _, block in
                if let title = block.title {
                    Text(verbatim: title).font(theme.font(size: 10, weight: .medium)).foregroundStyle(.stowMuted)
                }
                ForEach(Array(block.rows.enumerated()), id: \.offset) { _, row in DetailRowView(row: row) }
                if let quote = block.quote { quoted(quote) }
            }
            if !details.isComplete {
                Text("Some details are unavailable.").font(theme.font(size: 9)).foregroundStyle(.stowAmber)
            }
        } else if fetchesDetails, !isLoading {
            Text("Details are unavailable offline.").font(theme.font(size: 10)).foregroundStyle(.stowMuted)
        }
        ForEach(Array(card.links.enumerated()), id: \.offset) { _, link in
            if let url = URL(string: link.url) {
                Button {
                    AppStore.openLink(url)
                } label: {
                    Text(verbatim: link.title).underline()
                }
                .buttonStyle(.plain).font(theme.font(size: 10)).foregroundStyle(.stowMuted)
            }
        }
        // Ages line up on the right, like the row dates above them.
        Group {
            ForEach(Array(card.facts.enumerated()), id: \.offset) { _, fact in
                Text(verbatim: "\(fact.label) \(fact.date.shortAge())")
            }
        }.font(theme.font(size: 10)).foregroundStyle(.stowMuted).frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func quoted(_ quote: DetailQuote) -> some View {
        if quote.author != nil || quote.date != nil {
            HStack(spacing: 4) {
                if let author = quote.author {
                    Text(verbatim: author).font(theme.font(size: 10, weight: .medium))
                }
                if let date = quote.date {
                    MinuteAge(clock: clock) { now in Text(date.shortAge(relativeTo: now)) }
                }
            }.font(theme.font(size: 10)).foregroundStyle(.stowMuted)
        }
        Text(verbatim: quote.text).font(theme.font(size: 11)).foregroundStyle(.stowMuted).lineLimit(4)
            .textSelection(.enabled)
    }
}

/// One line of a card's details, with its value or its date's age at the end.
private struct DetailRowView: View {
    let row: DetailRow
    @Environment(\.stowTheme) private var theme

    var body: some View {
        Group {
            if row.mark == nil, row.value == nil, row.date == nil {
                label
            } else {
                HStack(spacing: 6) {
                    if let mark = row.mark {
                        // The state is read from the text beside it.
                        Image(systemName: mark.symbol).foregroundStyle(toneColor(mark.tone)).accessibilityHidden(true)
                    }
                    label.lineLimit(row.date == nil ? nil : 1)
                    Spacer(minLength: 4)
                    if let value = row.value { Text(verbatim: value).lineLimit(1) }
                    if let date = row.date { Text(date.shortAge()) }
                }
            }
        }.font(theme.font(size: 10)).foregroundStyle(.stowMuted)
    }

    @ViewBuilder private var label: some View {
        if let url = row.url.flatMap(URL.init(string:)) {
            Button {
                AppStore.openLink(url)
            } label: {
                Text(verbatim: row.label).underline()
            }.buttonStyle(.plain)
        } else {
            Text(verbatim: row.label)
        }
    }
}

extension DetailMark {
    fileprivate var symbol: String {
        switch self {
        case .success: "checkmark.circle"
        case .failure: "xmark.circle"
        case .pending: "clock"
        case .neutral: "minus.circle"
        case .unknown: "questionmark.circle"
        }
    }

    fileprivate var tone: ModuleTone {
        switch self {
        case .success: .success
        case .failure: .failure
        case .pending: .pending
        case .neutral, .unknown: .neutral
        }
    }
}

/// The icon beside a card's indicator: a check, a cross, or a dot while checks run.
private struct IndicatorIcon: View {
    let tone: ModuleTone
    @Environment(\.stowTheme) private var theme

    var body: some View {
        Image(systemName: symbol).font(theme.font(size: tone == .pending ? 6 : 9))
            .foregroundStyle(toneColor(tone)).accessibilityHidden(true)
    }

    private var symbol: String {
        switch tone {
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .pending, .neutral: "circle.fill"
        }
    }
}

/// A status color for a tone: green, red, amber, or muted.
func toneColor(_ tone: ModuleTone) -> StowColor {
    switch tone {
    case .success: .stowGreen
    case .failure: .stowRed
    case .pending: .stowAmber
    case .neutral: .stowMuted
    }
}

/// A small action icon on a card, sized like the card's expand button.
struct CardIconButton: View {
    let symbol: String
    let label: String
    let identifier: String
    var scale: Image.Scale = .medium
    var action: () -> Void
    @Environment(\.stowTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(theme.font(size: 9, weight: .medium)).imageScale(scale)
                .frame(width: 18, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.stowMuted)
        .help(label).accessibilityLabel(label).accessibilityIdentifier(identifier)
    }
}
