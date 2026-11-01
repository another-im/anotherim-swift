import os
import SwiftUI
import TranscriptSpikeCore

/// The spike's screen. What it answers is in the log (subsystem
/// im.narayana.anotherim.ios, category spike; `remote.sh logs`): for each
/// prepend, append and jump, the visible ids before and half a second after
/// (`spike.older` prepends with the list at rest, apart from a fling).
/// A prepend that kept the reader in place shows the same first id after.
///
/// Launch arguments (UserDefaults' argument domain):
///   -SpikeTotal <n>         the history's length (default 10000)
///   -SpikeSizeAnchor NO     drop `.defaultScrollAnchor(.bottom, for: .sizeChanges)`
///   -SpikePrependFix YES    after a prepend, scroll back to the old first id
///                           (`next`: on the next turn of the run loop)
///   -SpikeScript YES        a scripted run with no input: jump to #9900
///                           (-SpikeScriptFrom <id> for another), three
///                           prepends at rest, a receive of 20 (what macOS,
///                           where nothing taps, can be checked by)
///   -SpikeInverted YES      the list upside down (newest first, each row
///                           flipped back): older pages append at its end
public struct TranscriptSpikeView: View {
    @State private var transcript: SpikeTranscript
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var visible: ClosedRange<Int>?
    @State private var atBottom = true
    @State private var busy = false

    private let sizeAnchor = UserDefaults.standard.object(forKey: "SpikeSizeAnchor") as? Bool ?? true
    /// "", "YES" (at once) or "next" (on the next turn of the run loop).
    private let prependFix = UserDefaults.standard.string(forKey: "SpikePrependFix") ?? ""
    private let script = UserDefaults.standard.bool(forKey: "SpikeScript")
    private let inverted = UserDefaults.standard.bool(forKey: "SpikeInverted")
    private let log = Logger(subsystem: "im.narayana.anotherim.ios", category: "spike")

    public init() {
        let total = UserDefaults.standard.integer(forKey: "SpikeTotal")
        _transcript = State(initialValue: SpikeTranscript(total: total > 0 ? total : 10_000))
    }

    public var body: some View {
        NavigationStack {
            Group {
                if inverted {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(transcript.messages.reversed()) { message in
                                SpikeBubble(message: message)
                                    .scaleEffect(x: 1, y: -1)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, 12)
                    }
                    .scaleEffect(x: 1, y: -1)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(transcript.messages) { message in
                                SpikeBubble(message: message)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, 12)
                    }
                    .defaultScrollAnchor(.bottom)
                    .defaultScrollAnchor(sizeAnchor ? .bottom : nil, for: .sizeChanges)
                }
            }
            .scrollPosition($position)
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.1) { ids in
                guard let low = ids.min(), let high = ids.max() else { return }
                visible = low...high
                pageIfNeeded(low: low, high: high)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                // Flipped, the newest end is the content's top.
                inverted
                    ? geometry.visibleRect.minY <= 40
                    : geometry.visibleRect.maxY >= geometry.contentSize.height - 40
            } action: { _, isAtBottom in
                atBottom = isAtBottom
            }
            .navigationTitle(Text(verbatim: "Transcript spike"))
            .toolbar {
                ToolbarItemGroup {
                    Button("Older", systemImage: "arrow.up") { prependNow() }
                        .accessibilityIdentifier("spike.older")
                    Button("+1") { receive(1) }
                        .accessibilityIdentifier("spike.receive")
                    Button("+20") { receive(20) }
                        .accessibilityIdentifier("spike.burst")
                    Button("#1234") { jump(to: 1234) }
                        .accessibilityIdentifier("spike.jump")
                    Button("Bottom", systemImage: "arrow.down") { jumpToNewest() }
                        .accessibilityIdentifier("spike.bottom")
                }
            }
            .onAppear {
                log.notice("spike start total=\(transcript.total) sizeAnchor=\(sizeAnchor) prependFix=\(prependFix, privacy: .public) inverted=\(inverted)")
            }
            .task {
                if script { await runScript() }
            }
        }
    }

    private func pageIfNeeded(low: Int, high: Int) {
        guard !busy else { return }
        if transcript.hasOlder, let first = transcript.messages.first?.id, low - first < 10 {
            busy = true
            report("prepend") {
                transcript.loadOlder()
                keep(low)
            }
        } else if transcript.hasNewer, let last = transcript.messages.last?.id, last - high < 10 {
            busy = true
            report("append-page") { transcript.loadNewer() }
        }
    }

    /// A prepend with the list at rest, apart from any fling: what the reader
    /// sees should not move.
    private func prependNow() {
        guard let low = visible?.lowerBound, transcript.hasOlder else { return }
        busy = true
        report("prepend-at-rest") {
            transcript.loadOlder()
            keep(low)
        }
    }

    private func receive(_ count: Int) {
        let follow = atBottom && !transcript.hasNewer
        report("receive \(count) follow=\(follow)") {
            for _ in 0..<count { transcript.receive() }
            if follow {
                withAnimation { position.scrollTo(edge: newestEdge) }
            }
        }
    }

    private func jump(to id: Int) {
        report("jump \(id)") {
            transcript.load(around: id)
            Task { @MainActor in position.scrollTo(id: id, anchor: .center) }
        }
    }

    private func jumpToNewest() {
        report("newest") {
            if transcript.hasNewer { transcript.load(around: transcript.total - 1) }
            Task { @MainActor in position.scrollTo(edge: newestEdge) }
        }
    }

    /// After a prepend, puts `id` back at the top, as -SpikePrependFix says.
    private func keep(_ id: Int) {
        guard !inverted else { return }
        switch prependFix {
        case "next": Task { @MainActor in position.scrollTo(id: id, anchor: .top) }
        case "", "NO", "0": break
        default: position.scrollTo(id: id, anchor: .top)
        }
    }

    private func runScript() async {
        let pause = Duration.seconds(2)
        try? await Task.sleep(for: pause)
        let from = UserDefaults.standard.integer(forKey: "SpikeScriptFrom")
        jump(to: from > 0 ? from : 9900)
        try? await Task.sleep(for: pause)
        for _ in 0..<3 {
            prependNow()
            try? await Task.sleep(for: pause)
        }
        receive(20)
        try? await Task.sleep(for: pause)
        log.notice("spike script done")
    }

    /// The edge the newest message is at: the content's top when flipped.
    private var newestEdge: Edge { inverted ? .top : .bottom }

    /// Runs `change` and logs the visible ids before it and half a second after.
    private func report(_ event: String, _ change: () -> Void) {
        let before = describe(visible)
        let started = ContinuousClock.now
        change()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            let line = "spike \(event): visible \(before) -> \(describe(visible)), window \(transcript.messages.first?.id ?? -1)...\(transcript.messages.last?.id ?? -1), \(ContinuousClock.now - started)"
            log.notice("\(line, privacy: .public)")
            busy = false
        }
    }

    private func describe(_ range: ClosedRange<Int>?) -> String {
        range.map { "\($0.lowerBound)...\($0.upperBound)" } ?? "none"
    }
}

/// A plain bubble: text, and a picture whose size is known before it loads
/// (its fill changes after 300 ms, its height does not).
private struct SpikeBubble: View {
    let message: SpikeMessage
    @State private var pictureLoaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let aspect = message.pictureAspect {
                Rectangle()
                    .fill(pictureLoaded ? Color.teal : Color.gray.opacity(0.3))
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: 240)
                    .clipShape(.rect(cornerRadius: 12))
                    .task {
                        try? await Task.sleep(for: .milliseconds(300))
                        pictureLoaded = true
                    }
            }
            Text(verbatim: message.text)
                .font(.body)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            message.outgoing ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.15),
            in: .rect(cornerRadius: 18)
        )
        .frame(maxWidth: 300, alignment: message.outgoing ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: message.outgoing ? .trailing : .leading)
        .padding(.top, message.startsRun ? 8 : 0)
        .accessibilityIdentifier("spike.message.\(message.id)")
    }
}

#Preview {
    TranscriptSpikeView()
}
