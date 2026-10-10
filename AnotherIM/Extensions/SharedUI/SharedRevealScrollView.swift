import SwiftUI

struct SharedRevealScrollView<Reveal: View, Content: View>: View {
    private let showsIndicators: Bool
    private let revealHeight: CGFloat
    private let revealThreshold: CGFloat
    private let canKeepRevealPresented: () -> Bool
    private let reveal: () -> Reveal
    private let content: () -> Content

    @State private var offsetY: CGFloat = 0
    @State private var progress: CGFloat = 0
    @State private var isInteracting = false
    @State private var isPinned = false

    init(
        showsIndicators: Bool = true,
        revealHeight: CGFloat,
        revealThreshold: CGFloat = 0.87,
        canKeepRevealPresented: @escaping () -> Bool = { false },
        @ViewBuilder reveal: @escaping () -> Reveal,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.showsIndicators = showsIndicators
        self.revealHeight = revealHeight
        self.revealThreshold = revealThreshold
        self.canKeepRevealPresented = canKeepRevealPresented
        self.reveal = reveal
        self.content = content
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: showsIndicators) {
            content()
                .offset(y: isPinned ? revealHeight * progress : 0)
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, newValue in
            offsetY = newValue
            updateReveal(offsetY: newValue)
        }
        .onScrollPhaseChange { _, newPhase in
            isInteracting = newPhase == .tracking || newPhase == .interacting
            if !isInteracting {
                settleReveal()
            }
        }
        .overlay(alignment: .top) {
            reveal()
                .frame(height: revealHeight)
                .offset(y: -revealHeight * (1 - progress))
                .frame(height: revealHeight * progress, alignment: .top)
                .clipped()
                .allowsHitTesting(isPinned && progress >= 1)
        }
    }

    private func updateReveal(offsetY: CGFloat) {
        // Nothing to reveal (the EmptyView init): no progress to keep, and
        // overscroll / 0 would make it NaN, never equal to itself, so every
        // scroll would change state.
        guard revealHeight > 0 else { return }
        if canKeepRevealPresented() {
            isPinned = true
            setProgress(1, animated: true)
            return
        }

        if isPinned {
            updatePinned(offsetY: offsetY)
        } else {
            updatePulling(offsetY: offsetY)
        }
    }

    private func updatePulling(offsetY: CGFloat) {
        let overscroll = max(0, -offsetY)
        let nextProgress = min(overscroll / revealHeight, 1)
        setProgress(nextProgress, animated: false)
    }

    private func updatePinned(offsetY: CGFloat) {
        guard offsetY > 0 else {
            setProgress(1, animated: false)
            return
        }

        let nextProgress = max(0, 1 - offsetY / revealHeight)
        setProgress(nextProgress, animated: false)
        if nextProgress <= 0 {
            isPinned = false
        }
    }

    private func setProgress(_ value: CGFloat, animated: Bool) {
        let clampedValue = min(max(value, 0), 1)
        let changes = {
            progress = clampedValue
        }
        if animated {
            withAnimation(.snappy(duration: 0.18), changes)
        } else {
            changes()
        }
    }

    private func settleReveal() {
        guard revealHeight > 0, !isPinned else { return }
        if canKeepRevealPresented() || progress >= revealThreshold {
            isPinned = true
            setProgress(1, animated: true)
        } else {
            setProgress(0, animated: true)
        }
    }
}

extension SharedRevealScrollView where Reveal == EmptyView {
    init(showsIndicators: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.showsIndicators = showsIndicators
        revealHeight = 0
        revealThreshold = 1
        canKeepRevealPresented = { false }
        reveal = { EmptyView() }
        self.content = content
    }
}
