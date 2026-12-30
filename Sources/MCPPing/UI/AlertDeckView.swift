import SwiftUI

public struct AlertDeckView: View {
    @ObservedObject var store: AlertStore
    let onDismissTop: () -> Void

    // Uniform deck geometry so stacked card edges align with physical card-deck precision
    public static let cardWidth: CGFloat = 388
    public static let cardHeight: CGFloat = 246
    public static let maxVisibleDeckCards: Int = 5
    public static let deckStepX: CGFloat = 11
    public static let deckStepY: CGFloat = 11
    public static let glowPadding: CGFloat = 22
    public static let topLeftReserve: CGFloat = CGFloat(maxVisibleDeckCards - 1) * 11 + glowPadding

    public static var panelWidth: CGFloat {
        cardWidth + topLeftReserve + glowPadding
    }

    public static var panelHeight: CGFloat {
        cardHeight + topLeftReserve + glowPadding
    }

    // Exact same opaque base surface color for every card in the deck
    private static let cardBaseColor = Color(red: 0.10, green: 0.118, blue: 0.175)

    @State private var lastDisplayedAlert: AlertItem?
    @State private var newCardSlideOffset: CGFloat = 0
    @State private var newCardOpacity: Double = 1.0
    @State private var dragOffset: CGFloat = 0

    public init(store: AlertStore, onDismissTop: @escaping () -> Void) {
        self.store = store
        self.onDismissTop = onDismissTop
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if store.alerts.isEmpty {
                // Keep last card visually rendered while NSPanel plays its 0.25s slide-out fade animation
                if let snapshot = lastDisplayedAlert {
                    AlertCardSurface(
                        item: snapshot,
                        depth: 0,
                        totalCount: 1,
                        currentNumber: 1,
                        onPrevious: {},
                        onNext: {},
                        onDismiss: {}
                    )
                    .frame(width: Self.cardWidth, height: Self.cardHeight)
                    .padding(.trailing, Self.glowPadding)
                    .padding(.bottom, Self.glowPadding)
                }
            } else {
                let visibleItems = orderedVisibleDeck()
                ForEach(visibleItems, id: \.item.id) { entry in
                    let depth = entry.depth
                    let isTop = (depth == 0)

                    AlertCardSurface(
                        item: entry.item,
                        depth: depth,
                        totalCount: store.alerts.count,
                        currentNumber: store.currentIndex + 1,
                        onPrevious: {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                store.previousCard()
                            }
                        },
                        onNext: {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                store.nextCard()
                            }
                        },
                        onDismiss: {
                            onDismissTop()
                        }
                    )
                    .frame(width: Self.cardWidth, height: Self.cardHeight)
                    .offset(
                        x: -CGFloat(depth) * Self.deckStepX + (isTop ? newCardSlideOffset + dragOffset * 0.35 : 0),
                        y: -CGFloat(depth) * Self.deckStepY
                    )
                    .opacity(isTop ? newCardOpacity : 1.0)
                    .zIndex(Double(Self.maxVisibleDeckCards - depth))
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onTapGesture {
                        if !isTop {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                                store.bringToTop(id: entry.item.id)
                            }
                        }
                    }
                    .gesture(
                        isTop && store.alerts.count > 1
                        ? DragGesture(minimumDistance: 14)
                            .onChanged { value in
                                dragOffset = max(-90, min(90, value.translation.width))
                            }
                            .onEnded { value in
                                let horizontal = value.translation.width
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                    dragOffset = 0
                                    if horizontal < -38 {
                                        store.nextCard()
                                    } else if horizontal > 38 {
                                        store.previousCard()
                                    }
                                }
                            }
                        : nil
                    )
                    .animation(.spring(response: 0.36, dampingFraction: 0.84), value: depth)
                }
                .padding(.trailing, Self.glowPadding)
                .padding(.bottom, Self.glowPadding)
            }
        }
        .frame(width: Self.panelWidth, height: Self.panelHeight, alignment: .bottomTrailing)
        .onAppear {
            if let top = store.topAlert {
                lastDisplayedAlert = top
            }
        }
        .onChange(of: store.topAlert) { _, newTop in
            if let newTop {
                lastDisplayedAlert = newTop
            }
        }
        .onChange(of: store.arrivalRevision) { oldVal, newVal in
            guard newVal != oldVal else { return }
            if let top = store.topAlert {
                lastDisplayedAlert = top
            }
            // When stacking onto an already-visible deck, slide + fade the newly arrived top card in from right edge
            if store.alerts.count > 1 {
                newCardSlideOffset = 88
                newCardOpacity = 0.0
                withAnimation(.spring(response: 0.40, dampingFraction: 0.82)) {
                    newCardSlideOffset = 0
                    newCardOpacity = 1.0
                }
            } else {
                newCardSlideOffset = 0
                newCardOpacity = 1.0
            }
        }
    }

    private struct DeckEntry {
        let item: AlertItem
        let depth: Int
    }

    /// Returns up to `maxVisibleDeckCards` ordered back-to-front so painter's order & zIndex match cleanly.
    private func orderedVisibleDeck() -> [DeckEntry] {
        let entries = store.alerts.map { item in
            DeckEntry(item: item, depth: store.deckDepth(of: item))
        }
        .filter { $0.depth < Self.maxVisibleDeckCards }
        .sorted { $0.depth > $1.depth } // deepest rendered first, depth 0 rendered last (on top)

        return entries
    }
}

private struct AlertCardSurface: View {
    let item: AlertItem
    let depth: Int
    let totalCount: Int
    let currentNumber: Int
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onDismiss: () -> Void

    // Exact same base card color across all stacked cards
    private static let baseCardColor = Color(red: 0.10, green: 0.118, blue: 0.175)
    private static let cornerRadius: CGFloat = 18

    private var isTopCard: Bool {
        depth == 0
    }

    /// Progressive luminance dimming for cards deeper in the stack while keeping the exact same base hue.
    private var stackDimOpacity: Double {
        switch depth {
        case 0: return 0.0
        case 1: return 0.25
        case 2: return 0.45
        case 3: return 0.62
        default: return 0.75
        }
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    var body: some View {
        ZStack {
            // 1. Opaque solid card surface (identical color across every card in the deck)
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(Self.baseCardColor)
                .shadow(
                    color: Color.black.opacity(isTopCard ? 0.50 : 0.32),
                    radius: isTopCard ? 14 : 7,
                    x: 0,
                    y: isTopCard ? 6 : 3
                )

            // 2. Card foreground content
            VStack(alignment: .leading, spacing: 11) {
                headerRow
                taskSection
                if !item.informationalOnly, let needed = item.neededFromUser, !needed.isEmpty {
                    neededFromUserSection(needed)
                } else {
                    informationalSpacerSection
                }
                Spacer(minLength: 0)
                footerRow
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)

            // 3. Progressive dimming overlay for cards lower in the stack (base color stays identical, dims progressively)
            if depth > 0 {
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .fill(Color.black.opacity(stackDimOpacity))
                    .allowsHitTesting(false)

                // Subtle static edge separator so stacked card edges remain crisply distinguishable
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(max(0.08, 0.24 - Double(depth) * 0.045)),
                        lineWidth: 1.0
                    )
                    .allowsHitTesting(false)
            }

            // 4. Animated glowing edge on the top-most card only
            if isTopCard {
                AnimatedGlowingBorder(cornerRadius: Self.cornerRadius)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Subviews

    private var headerRow: some View {
        HStack(spacing: 8) {
            // Application / Agent badge
            HStack(spacing: 6) {
                Circle()
                    .fill(item.informationalOnly ? Color(red: 0.22, green: 0.82, blue: 0.96) : Color(red: 1.0, green: 0.68, blue: 0.24))
                    .frame(width: 7, height: 7)
                Text(item.agent)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.96))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.09))
            )

            Text(Self.timeFormatter.string(from: item.createdAt))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.45))

            Spacer(minLength: 4)

            // Type pill
            Text(item.informationalOnly ? "INFO" : "ACTION NEEDED")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(
                    item.informationalOnly
                    ? Color(red: 0.38, green: 0.88, blue: 0.98)
                    : Color(red: 1.0, green: 0.78, blue: 0.34)
                )
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            item.informationalOnly
                            ? Color(red: 0.14, green: 0.65, blue: 0.85).opacity(0.20)
                            : Color(red: 0.95, green: 0.58, blue: 0.12).opacity(0.20)
                        )
                )

            if isTopCard {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Dismiss alert")
            }
        }
    }

    private var taskSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("TASK")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Color.white.opacity(0.46))

            Text(item.task)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.97))
                .lineLimit(item.informationalOnly ? 4 : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func neededFromUserSection(_ needed: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "hand.point.right.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(red: 0.30, green: 0.86, blue: 0.98))
                Text("NEEDED FROM YOU")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color(red: 0.45, green: 0.88, blue: 0.98))
            }

            Text(needed)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(3)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.16, green: 0.22, blue: 0.34).opacity(0.72))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(red: 0.28, green: 0.82, blue: 0.98).opacity(0.28), lineWidth: 1)
                )
        )
    }

    private var informationalSpacerSection: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(Color(red: 0.35, green: 0.85, blue: 0.97).opacity(0.85))
            Text("Informational update — no action required from you.")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.62))
        }
        .padding(.top, 4)
    }

    private var footerRow: some View {
        HStack(spacing: 10) {
            if totalCount > 1 {
                HStack(spacing: 6) {
                    Button(action: onPrevious) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Previous card in stack")

                    HStack(spacing: 4) {
                        Image(systemName: "square.stack.3d.down.right.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(red: 0.36, green: 0.86, blue: 0.98))
                        Text("\(currentNumber) of \(totalCount)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.86))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )

                    Button(action: onNext) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Next card in stack")
                }
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(red: 0.32, green: 0.86, blue: 0.98))
                    Text(" stays until dismissed")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            }

            Spacer(minLength: 8)

            if isTopCard {
                Button(action: onDismiss) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("Dismiss")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Color(red: 0.05, green: 0.08, blue: 0.14))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.32, green: 0.90, blue: 0.99),
                                        Color(red: 0.45, green: 0.68, blue: 0.99)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Smooth 60fps rotating luminous border + outer ambient halo around the top-most card.
private struct AnimatedGlowingBorder: View {
    let cornerRadius: CGFloat

    private static let glowPalette: [Color] = [
        Color(red: 0.13, green: 0.88, blue: 0.98), // Electric Cyan
        Color(red: 0.35, green: 0.62, blue: 1.00), // Azure Blue
        Color(red: 0.56, green: 0.45, blue: 0.99), // Electric Indigo
        Color(red: 0.16, green: 0.72, blue: 0.96), // Sky Cyan
        Color(red: 0.13, green: 0.88, blue: 0.98)  // Seamless wrap back to Electric Cyan
    ]

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let degrees = (t * 88.0).truncatingRemainder(dividingBy: 360.0)
            let pulse = 0.74 + 0.26 * sin(t * 2.6)
            let gradient = AngularGradient(
                gradient: Gradient(colors: Self.glowPalette),
                center: .center,
                angle: .degrees(degrees)
            )

            ZStack {
                // Soft luminous outer bloom
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(gradient, lineWidth: 5.0)
                    .blur(radius: 7.5)
                    .opacity(0.72 * pulse)

                // Crisp high-definition glowing edge
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(gradient, lineWidth: 2.2)
            }
        }
    }
}
