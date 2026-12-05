import SwiftUI
import TorPlayerCore
import UIKit

// The pieces of the "soft cards" look: cards, chips, rings and the tab bar.

/// Spacing on a 4 and 8 point grid. Things that belong together sit closer.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

extension Font {
    // Four sizes and two weights for the whole app.
    static let screenTitle = Font.largeTitle.weight(.bold)
    static let heading = Font.title3.weight(.semibold)
    static let cardTitle = Font.subheadline.weight(.semibold)
    static let bodyText = Font.subheadline
    static let meta = Font.caption
}

/// Short touches of feedback for the moments that matter.
@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

/// A small rounded label, or with [large] a button-sized one.
struct Chip: View {
    private let text: Text
    private let icon: String?
    private let filled: Bool
    private let large: Bool
    private let wide: Bool

    init(
        text: LocalizedStringKey, icon: String? = nil, filled: Bool = false, large: Bool = false,
        wide: Bool = false
    ) {
        self.text = Text(text)
        self.icon = icon
        self.filled = filled
        self.large = large
        self.wide = wide
    }

    /// Words that are shown as they are, such as a search or a source's name.
    init(verbatim: String, icon: String? = nil, filled: Bool = false) {
        text = Text(verbatim: verbatim)
        self.icon = icon
        self.filled = filled
        large = false
        wide = false
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            if let icon { Image(systemName: icon).font(.meta.weight(.semibold)) }
            text.lineLimit(1)
        }
        .font(large ? .cardTitle : .meta.weight(.semibold))
        .padding(.horizontal, large ? Space.l : 12)
        .frame(maxWidth: wide ? .infinity : nil, minHeight: large ? 44 : 32)
        .foregroundStyle(filled ? Brand.onViolet : Brand.chipText)
        .background(filled ? Brand.violet : Brand.chip, in: Capsule())
    }
}

extension View {
    /// A rounded card with a faint edge, in place of a shadow.
    func card(_ fill: Color = Brand.card) -> some View {
        padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Brand.violet.opacity(0.10), lineWidth: 0.5)
            )
    }

    /// A list row that stands on its own, without the list's lines and boxes.
    func plainRow() -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: Space.l, bottom: 6, trailing: Space.l))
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

/// How far along something is, as a circle. Finishing gets a small flourish.
struct ProgressRing: View {
    let value: Double
    var done = false
    @State private var popped = false
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        ZStack {
            Circle().stroke(Brand.chip, lineWidth: 4)
            Circle()
                .trim(from: 0, to: min(max(done ? 1 : value, 0), 1))
                .stroke(done ? Brand.teal : Brand.violet, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(calm ? nil : .easeOut(duration: 0.4), value: value)
            if done {
                Image(systemName: "checkmark")
                    .font(.meta.weight(.semibold))
                    .foregroundStyle(Brand.teal)
                    .scaleEffect(popped || calm ? 1 : 0.3)
                    .onAppear {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.5)) { popped = true }
                    }
            } else {
                Text("\(Int(value * 100))").font(.meta.monospacedDigit().weight(.semibold))
            }
        }
        .frame(width: 44, height: 44)
        .accessibilityElement()
        .accessibilityLabel(done ? "Finished" : "Downloading")
        .accessibilityValue("\(Int((done ? 1 : value) * 100))%")
    }
}

/// A round button with a symbol, at least as big as a fingertip.
struct RoundButton: View {
    let icon: String
    let label: LocalizedStringKey
    var filled = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.cardTitle)
                .foregroundStyle(filled ? Brand.onViolet : Brand.violet)
                .frame(width: 44, height: 44)
                .background(filled ? Brand.violet : Brand.chip, in: Circle())
        }
        // Several such buttons can share one list row.
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

/// Chips placed one after another, onto new lines as needed.
struct Flow: Layout {
    var spacing: CGFloat = Space.s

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

/// An empty screen, as an invitation with something to tap.
struct EmptyState<Actions: View>: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: Space.m) {
            LogoMark(size: 64)
            Text(title).font(.heading)
            Text(message)
                .font(.bodyText)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Flow(spacing: Space.s) { actions }
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xl)
    }
}

/// A stand-in for a result card while the sources answer.
struct SkeletonCard: View {
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            bar(height: 14)
            bar(height: 14).frame(maxWidth: 220, alignment: .leading)
            HStack(spacing: Space.s) {
                bar(height: 24).frame(width: 56)
                bar(height: 24).frame(width: 56)
            }
        }
        .card()
        .opacity(dim ? 0.55 : 1)
        .accessibilityHidden(true)
        .onAppear {
            guard !calm else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
        }
    }

    private func bar(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Brand.chip)
            .frame(height: height)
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
                    if !chosen { Haptics.select() }
                    tab = item.id
                } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: 19, weight: chosen ? .semibold : .regular))
                        .foregroundStyle(chosen ? Brand.onViolet : Color.secondary)
                        .frame(width: 52, height: 40)
                        .background(chosen ? Brand.violet : .clear, in: Capsule())
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(chosen ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, Space.xs)
        .background(Brand.card, in: Capsule())
        .overlay(Capsule().stroke(Brand.violet.opacity(0.10), lineWidth: 0.5))
        // A shadow of the background's own hue, never plain grey.
        .shadow(color: Brand.shadow, radius: 14, y: 6)
        .frame(maxWidth: 520)
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.xs)
        .frame(maxWidth: .infinity)
        .background(Brand.background.ignoresSafeArea())
    }
}
