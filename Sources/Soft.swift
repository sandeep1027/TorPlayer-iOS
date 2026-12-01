import SwiftUI
import TorPlayerCore

// The pieces of the "soft cards" look: cards, chips, rings and the tab bar.

/// A small rounded label.
struct Chip: View {
    private let text: Text
    private let icon: String?
    private let filled: Bool

    init(text: LocalizedStringKey, icon: String? = nil, filled: Bool = false) {
        self.text = Text(text)
        self.icon = icon
        self.filled = filled
    }

    /// Words that are shown as they are, such as a search or a source's name.
    init(verbatim: String, icon: String? = nil, filled: Bool = false) {
        text = Text(verbatim: verbatim)
        self.icon = icon
        self.filled = filled
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.caption2) }
            text.lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .foregroundStyle(filled ? Brand.onViolet : Brand.chipText)
        .background(filled ? Brand.violet : Brand.chip, in: Capsule())
    }
}

extension View {
    /// A rounded card.
    func card(_ fill: Color = Brand.card) -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// A list row that stands on its own, without the list's lines and boxes.
    func plainRow() -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
    }

    /// A list row drawn as a card.
    func cardRow(_ fill: Color = Brand.card) -> some View {
        card(fill).plainRow()
    }

    /// The look of a screen made of cards.
    func cardList() -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
    }
}

/// How far along something is, as a circle.
struct ProgressRing: View {
    let value: Double
    var done = false

    var body: some View {
        ZStack {
            Circle().stroke(Brand.chip, lineWidth: 4)
            Circle()
                .trim(from: 0, to: min(max(done ? 1 : value, 0), 1))
                .stroke(done ? Brand.teal : Brand.violet, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if done {
                Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(Brand.teal)
            } else {
                Text("\(Int(value * 100))").font(.caption.monospacedDigit().weight(.semibold))
            }
        }
        .frame(width: 44, height: 44)
        .accessibilityElement()
        .accessibilityLabel(done ? "Finished" : "Downloading")
        .accessibilityValue("\(Int((done ? 1 : value) * 100))%")
    }
}

/// A round button with a symbol.
struct RoundButton: View {
    let icon: String
    let label: LocalizedStringKey
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.footnote.weight(.bold))
                .foregroundStyle(filled ? Brand.onViolet : Brand.violet)
                .frame(width: 38, height: 38)
                .background(filled ? Brand.violet : Brand.chip, in: Circle())
        }
        // Several such buttons can share one list row.
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

/// Chips placed one after another, onto new lines as needed.
struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let placed = arrange(subviews, width)
        return CGSize(width: proposal.width ?? placed.size.width, height: placed.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(subviews, bounds.width).points) {
            view.place(
                at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
        }
    }

    private func arrange(_ subviews: Subviews, _ width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (points, CGSize(width: widest, height: y + line))
    }
}

/// The floating bar that switches between the main screens.
struct PillTabBar: View {
    @Binding var tab: AppTab

    private struct Item: Identifiable {
        let id: AppTab
        let icon: String
        let label: LocalizedStringKey
    }

    private let items = [
        Item(id: .home, icon: "house", label: "Home"),
        Item(id: .search, icon: "magnifyingglass", label: "Search"),
        Item(id: .downloads, icon: "arrow.down.circle", label: "Downloads"),
        Item(id: .library, icon: "square.stack", label: "Library"),
        Item(id: .settings, icon: "gearshape", label: "Settings"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let chosen = item.id == tab
                Button {
                    tab = item.id
                } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: 19, weight: chosen ? .semibold : .regular))
                        .foregroundStyle(chosen ? Brand.onViolet : Color.secondary)
                        .frame(width: 52, height: 38)
                        .background(chosen ? Brand.violet : .clear, in: Capsule())
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(chosen ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Brand.card, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        .frame(maxWidth: 520)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Brand.background.ignoresSafeArea())
    }
}
