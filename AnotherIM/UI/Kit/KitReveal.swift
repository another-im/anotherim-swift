import SwiftUI

/// A vertical scroll whose top hides a line (a list's search) until the list is pulled down past most of its
/// height; then it stays, the content moved down under it, until scrolled away. It also stays while `keeps`
/// holds (words in the search) and comes on each `revealRequests` change (⌘F). Its height is the line's own, so
/// a larger text size grows it. Each `topRequests` change scrolls it to its start: a mark in the content would be
/// found moved down under the line, and the scroll would stop that much short.
struct KitRevealScroll<Reveal: View, Content: View>: View {
    var keeps: Bool = false
    var revealRequests = 0
    var topRequests = 0
    /// how far the content is moved down under the line, kept up to date for whoever draws beside it
    var shift: Binding<CGFloat> = .constant(0)
    @ViewBuilder let reveal: () -> Reveal
    @ViewBuilder let content: () -> Content

    /// pulled past this share of the line's height, a release keeps it
    private static var threshold: CGFloat { 0.87 }

    @State private var height: CGFloat = SharedStyle.SearchBar.height
    @State private var progress: CGFloat = 0
    @State private var isPinned = false

    private static var topMark: String { "kit.reveal.top" }

    var body: some View {
        ScrollViewReader { proxy in
            scroll
                .onChange(of: topRequests) {
                    withAnimation(SharedStyle.Motion.bar) { proxy.scrollTo(Self.topMark, anchor: .top) }
                }
        }
    }

    private var scroll: some View {
        ScrollView {
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: 0)
                    .id(Self.topMark)
                content()
                    .offset(y: isPinned ? height * progress : 0)
            }
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            follow(offset)
        }
        .onScrollPhaseChange { _, phase in
            if phase == .idle || phase == .decelerating { settle() }
        }
        .overlay(alignment: .top) {
            reveal()
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max($0, 1) }
                .offset(y: -height * (1 - progress))
                .frame(height: height * progress, alignment: .top)
                .clipped()
                .opacity(progress > 0 ? 1 : 0)
                .allowsHitTesting(isPinned && progress >= 1)
                .accessibilityHidden(progress < 1)
        }
        .onChange(of: isPinned ? height * progress : 0, initial: true) { _, value in shift.wrappedValue = value }
        .onChange(of: revealRequests) { pin() }
        .onChange(of: keeps) { _, keeps in
            if keeps { pin() }
        }
    }

    private func follow(_ offset: CGFloat) {
        if keeps {
            pin()
        } else if isPinned {
            progress = offset > 0 ? max(0, 1 - offset / height) : 1
            if progress <= 0 { isPinned = false }
        } else {
            progress = min(max(0, -offset) / height, 1)
        }
    }

    private func settle() {
        guard !isPinned else { return }
        if keeps || progress >= Self.threshold {
            pin()
        } else {
            withAnimation(.snappy(duration: 0.18)) { progress = 0 }
        }
    }

    private func pin() {
        isPinned = true
        guard progress < 1 else { return }
        withAnimation(.snappy(duration: 0.18)) { progress = 1 }
    }
}
