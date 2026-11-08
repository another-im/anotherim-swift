import AnotherComponents
import AnotherDesign
import AnotherModels
import ConversationCore
import SwiftUI

/// The transcript: a plain `ScrollView` over a `LazyVStack`, oldest at the
/// top, one code for iOS and the Mac (an upside-down list broke iOS 26's
/// chrome).
///
/// - It pages when the reader comes within `max(400pt, a screen)` of an
///   edge, not when they hit it.
/// - Following the newest is a state only the reader changes (a drag, the
///   wheel, a key): content growing (a picture, the keyboard) does not stop
///   it, and whether it was on is read before a row goes in. A drag stops
///   it while it lasts; the rest after it says whether it goes on.
/// - Reading above, new rows leave the place alone and count on the "down"
///   button; our own send always goes down.
/// - A page above keeps the first row where it was. It waits while the
///   transcript moves (rows put in under a fling moved the reader by a
///   page, iOS 18 and 26), and every row is a message's (a day's header of
///   its own moved up with a page of its day, and the reader with it);
///   iOS 18 has the row put back too.
/// - A jump lands on its row, before the opening's "go to the bottom".
struct TranscriptView: View {
    @Environment(ConversationModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let onCall: (Bool) -> Void
    @State private var position = ScrollPosition(idType: String.self)
    /// Every scroll the transcript makes goes through the proxy: a
    /// `ScrollPosition` set to the value it holds already does not move.
    @State private var scroller: ScrollViewProxy?
    @State private var visible: [String] = []
    @State private var atBottom = true
    @State private var scrolling = false
    /// The floating day: on while the reader scrolls, and a second after.
    @State private var showsDate = false
    @State private var width: CGFloat = 400
    @State private var nearTop = false
    @State private var nearBottom = false
    /// The opening page has been laid out at the bottom: before that the
    /// geometry still says "near the top", and pages above would pile up.
    @State private var settled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// About 72 characters of the body at the reader's text size.
    @ScaledMetric(relativeTo: .body) private var readableWidth = Bubble.readableWidth

    var body: some View {
        let rows = model.rows
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(spacing: 0) {
                // Nothing comes and goes above the rows (a spinner would): the
                // scroll keeps its place by the rows alone.
                ForEach(rows) { row in
                    rowView(row)
                }
                if !model.typing.isEmpty {
                    TypingRow(names: model.typing).id("typing")
                }
                Color.clear.frame(height: Space.small).id("bottom")
            }
            .scrollTargetLayout()
        }
        .onAppear { scroller = proxy }
        }
        .modifier(SoftEdges())
        .environment(\.bubbleWidth, min(width * Bubble.maxWidthFraction, readableWidth))
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollPosition($position)
        .scrollDismissesKeyboard(.interactively)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onScrollGeometryChange(for: Edges.self) { geometry in
            let reach = max(400, geometry.containerSize.height)
            let top = geometry.contentOffset.y + geometry.contentInsets.top
            let below = geometry.contentSize.height - geometry.visibleRect.maxY
            return Edges(nearTop: top < reach, nearBottom: below < reach, atBottom: below < 40)
        } action: { _, edges in
            atBottom = edges.atBottom
            if edges.nearTop != nearTop { nearTop = edges.nearTop }
            if edges.nearBottom != nearBottom { nearBottom = edges.nearBottom }
        }
        // The window or its insets changed (the keyboard, a banner): the newest stays in view while followed.
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { old, new in
            if old != new, model.isFollowing, model.window.atTail { scroller?.scrollTo("bottom", anchor: .bottom) }
        }
        .onScrollPhaseChange { old, phase in
            // The reader's own scrolling, not a scroll the transcript made.
            let reading = phase == .interacting || phase == .decelerating
            scrolling = reading
            model.window.holdsOlder = reading
            // Only the reader stops following, or starts it again: a rest after their own scroll.
            // Their finger on it stops it at once: nothing scrolls the transcript under a drag.
            if phase == .interacting { model.isFollowing = false }
            if phase == .idle, old == .interacting || old == .decelerating { model.isFollowing = atBottom && model.window.atTail }
        }
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.3) { ids in
            visible = ids
            markSeen(ids)
        }
        // Pages go out as tasks of their own: a view's task would be
        // cancelled, request and all, the moment its id moved.
        .onChange(of: nearTop) { _, near in
            if near, settled { Task { await loadOlder() } }
        }
        .task(id: model.window.messages.isEmpty) {
            guard !model.window.messages.isEmpty, !settled else { return }
            // iOS 18 lays the rows out over a few passes, the first "go to
            // the bottom" landing short: once more when they have settled.
            try? await Task.sleep(for: .milliseconds(300))
            if model.isFollowing, model.window.jumpedTo == nil { scroller?.scrollTo("bottom", anchor: .bottom) }
            try? await Task.sleep(for: .milliseconds(300))
            settled = true
            if nearTop { await loadOlder() }
        }
        .onChange(of: "\(nearBottom) \(model.window.atTail) \(model.window.messages.last?.key ?? 0)", initial: true) { _, _ in
            if nearBottom, !model.window.atTail { Task { await model.window.loadNewer() } }
        }
        .onChange(of: model.window.revision) { _, _ in
            follow()
        }
        .onChange(of: model.window.jumpedTo?.revision) { _, _ in land() }
        // A timer, cancelled by the next change of `scrolling` (not a request: nothing is lost).
        .task(id: scrolling) {
            if !scrolling {
                guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            }
            withAnimation(.easeInOut(duration: 0.25)) { showsDate = scrolling }
        }
        .onChange(of: model.typing) { _, typing in
            if !typing.isEmpty, model.isFollowing { scroller?.scrollTo("typing") }
        }
        .overlay(alignment: .top) {
            if let error = model.window.loadError {
                RetryRow(error: error).anotherGlass(in: .rect(cornerRadius: 16)).padding(Space.small)
            } else if model.window.isLoadingOlder, nearTop {
                ProgressView().padding(Space.small).anotherGlass(in: .circle).padding(Space.small)
            } else {
                floatingDate
            }
        }
        // The composer's jump button (`JumpToNewestButton`): when to show, and where it goes.
        .onChange(of: !atBottom || !model.window.atTail, initial: true) { _, away in
            withAnimation(reduceMotion ? nil : .snappy) { model.awayFromNewest = away }
        }
        .onChange(of: model.newestRequests) { _, _ in
            // The edge, which a lazy stack reaches from anywhere; then the
            // last row once the rows between are laid out (iOS 18 lands short).
            position.scrollTo(edge: .bottom)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                scroller?.scrollTo("bottom", anchor: .bottom)
            }
        }
        .alert(Text("Message not found", bundle: .module), isPresented: Binding(get: { model.window.jumpMissed }, set: { model.window.jumpMissed = $0 })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text("It is not stored on this device.", bundle: .module)
        }
    }

    private struct Edges: Equatable {
        var nearTop: Bool
        var nearBottom: Bool
        var atBottom: Bool
    }

    private func rowView(_ row: TranscriptRow) -> some View {
        VStack(spacing: 0) {
            if let day = row.day { DayHeader(date: day) }
            if row.unreadAbove { UnreadDivider() }
            switch row.item {
            case .event(let message): EventRowView(message: message, onCall: onCall)
            case .notices(let notices): NoticesRow(notices: notices, onCall: onCall)
            case .message(let bubble): MessageCell(row: bubble)
            }
        }
    }

    // MARK: Paging and following

    private func loadOlder() async {
        guard !model.window.olderExhausted, !model.window.isLoadingOlder else { return }
        let top = visible.first { $0 != "bottom" && $0 != "typing" }
        let before = model.window.messages.count
        // iOS 18 lets the rows above push the reader's row down; it is put
        // back in the turn the rows go in, before they are drawn.
        #if os(iOS)
        if #unavailable(iOS 26), let top {
            model.window.willShow = { [scroller] change in
                if case .prepended = change { scroller?.scrollTo(top, anchor: .top) }
            }
        }
        #endif
        await model.window.loadOlder()
        model.window.willShow = nil
        let added = model.window.messages.count > before
        // Still at the top once the page is laid out (a short page): the next one.
        if added {
            try? await Task.sleep(for: .milliseconds(400))
            if nearTop { await loadOlder() }
        }
    }

    /// A change of the rows: following, the newest stays in view; else the
    /// place stays where it is.
    private func follow() {
        guard model.window.change == .appended || model.window.change == .reset else { return }
        if model.isFollowing, model.window.atTail {
            if model.window.change == .reset {
                scroller?.scrollTo("bottom", anchor: .bottom)
            } else {
                withAnimation(.easeOut(duration: 0.2)) { scroller?.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private func land() {
        // Folded notices go by their newest's id.
        guard let key = model.window.jumpedTo?.key, let id = model.rows.first(where: { $0.messages.contains { $0.key == key } })?.id else { return }
        model.isFollowing = false
        Task { @MainActor in scroller?.scrollTo(id, anchor: .center) }
    }

    private func markSeen(_ ids: [String]) {
        guard scenePhase == .active else { return }
        let shown = Set(ids)
        if let newest = model.window.messages.last(where: { shown.contains($0.id) && !$0.sender.isMe }) {
            model.saw(newest)
        }
    }

    // MARK: Overlays

    @ViewBuilder
    private var floatingDate: some View {
        if showsDate, let first = visible.first,
           let message = model.window.messages.first(where: { $0.id == first }) {
            Pill(floating: true) { Text(verbatim: TimeText().dayLabel(message.date)).font(.systemPill.weight(.semibold)).foregroundStyle(.systemMessageText) }
                .padding(.top, Space.small)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }
}

/// The jump to the newest message, over the composer. It lies over the
/// whole chat, not over the transcript: on 26 the bar (`safeAreaBar`) lies
/// above the transcript's own overlays and took their taps. Nor in the bar:
/// see `ConversationView`.
struct JumpToNewestButton: View {
    @Environment(ConversationModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !model.readOnly, model.awayFromNewest {
            Button {
                Task { await model.jumpToNewest() }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
                    .anotherGlass(in: .circle, interactive: true)
                    .overlay(alignment: .topTrailing) {
                        if model.unseenBelow > 0 {
                            UnreadBadge(count: model.unseenBelow).offset(x: 6, y: -6)
                        }
                    }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.regular)
            .padding(.bottom, Space.small)
            .accessibilityLabel(model.unseenBelow > 0 ? Text("Scroll to the newest, \(model.unseenBelow) new", bundle: .module) : Text("Scroll to the newest", bundle: .module))
            .accessibilityIdentifier("transcript.down")
            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
        }
    }
}

/// "Could not load", and Retry.
private struct RetryRow: View {
    let error: String
    @Environment(ConversationModel.self) private var model

    var body: some View {
        VStack(spacing: Space.tight) {
            Text(verbatim: error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { Task { await model.window.retry() } } label: { Text("Retry", bundle: .module) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(Space.medium)
        .frame(maxWidth: .infinity)
    }
}

/// The Mac's toolbar over the transcript fades into it, as a phone's does:
/// its own hard edge draws a line under the toolbar. On a phone the composer's
/// edge is asked for by name: left to the bar, it showed only while the bar
/// changed (the jump button coming and going in it, before it moved out).
private struct SoftEdges: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 26, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
        #else
        if #available(iOS 26, *) {
            content.scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            content
        }
        #endif
    }
}
