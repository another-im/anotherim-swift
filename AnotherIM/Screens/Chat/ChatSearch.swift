import Foundation

/// Finding a message in the open chat, one hit at a time in the history
/// itself (anotherim-js `state/chat-search.ts`): hits come newest first,
/// a page at a time from the store; older walks down the list and reads
/// the next page past its end, newer walks back. Each step lands the
/// history on the hit (`show`). With `server` on, where the archive can
/// search, a first page asks it too: tacky stores what it finds and
/// answers from the store, which alone holds OMEMO bodies.
@MainActor
final class ChatSearchModel: ObservableObject {
    @Published private(set) var isOpen = false
    @Published var query = "" {
        didSet {
            if query != oldValue { typed() }
        }
    }
    @Published private(set) var hits: [TackyMessage] = []
    /// The hit the history shows; -1 before the first lands.
    @Published private(set) var index = -1
    @Published private(set) var isComplete = false
    @Published private(set) var isSearching = false
    /// A search has run for the query in the field.
    @Published private(set) var hasSearched = false
    @Published private(set) var hasFailed = false
    /// Searches also ask the archive; kept across closes.
    @Published private(set) var server = false
    /// The archive can search, so the server toggle is offered.
    @Published private(set) var remoteAvailable = false
    /// Moved by every open, so a field already up takes the keys again.
    @Published private(set) var focusRequest = 0
    /// The hit the history shows and where its words matched, for its bubble to mark.
    @Published private(set) var marked: ChatSearchMark?

    static let pageSize = 30
    static let typingPause = Duration.milliseconds(250)

    let owner: BareJID
    let chat: String
    /// Lands the history on the message stored at a stamp.
    var show: @MainActor (Int64) -> Void = { _ in }

    private let api: @MainActor () -> TackyAPI?
    private let tag: String
    private var cursor: Int64 = 0
    /// The query the hits answer, which paging repeats.
    private var matched = ""
    /// A step waits for the page that will hold its hit.
    private var pending = false
    private var typingTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    /// Moved by every open and close, so a late answer about the archive is dropped.
    private var capsGeneration: UInt64 = 0

    init(owner: BareJID, chat: String, api: @escaping @MainActor () -> TackyAPI?) {
        self.owner = owner
        self.chat = chat
        self.api = api
        tag = "\(chat)/search"
    }

    var hasOlder: Bool {
        hasSearched && (index + 1 < hits.count || !isComplete)
    }

    var hasNewer: Bool {
        index > 0
    }

    func open() {
        focusRequest &+= 1
        guard !isOpen else { return }
        isOpen = true
        askArchive()
    }

    func close() {
        guard isOpen else { return }
        capsGeneration &+= 1
        drop()
        isOpen = false
        remoteAvailable = false
        query = ""
        reset()
    }

    func toggleServer() {
        server.toggle()
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { run() }
    }

    /// Return in the field: a query nothing has answered yet is searched, else the next older hit.
    func submit() {
        if typingTask != nil || (!query.isEmpty && !hasSearched) {
            run()
        } else {
            older()
        }
    }

    func older() {
        if index + 1 < hits.count {
            land(index + 1)
        } else if !isComplete, !isSearching, cursor > 0 {
            pending = true
            issue(appending: true)
        }
    }

    func newer() {
        if index > 0 { land(index - 1) }
    }

    func run() {
        typingTask?.cancel()
        typingTask = nil
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        cancel()
        matched = text
        cursor = 0
        pending = true
        hits = []
        index = -1
        marked = nil
        hasSearched = true
        isComplete = false
        hasFailed = false
        issue(appending: false)
    }

    private func askArchive() {
        guard let api = api() else { return }
        capsGeneration &+= 1
        let asked = capsGeneration
        Task { [weak self, owner, chat] in
            let yes = (try? await api.mamFulltextSupported(owner.rawValue, chat: chat)) ?? false
            guard let self, asked == capsGeneration, isOpen else { return }
            remoteAvailable = yes
        }
    }

    private func typed() {
        typingTask?.cancel()
        typingTask = nil
        guard isOpen else { return }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drop()
            reset()
            return
        }
        typingTask = Task { [weak self] in
            try? await Task.sleep(for: ChatSearchModel.typingPause)
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    private func issue(appending: Bool) {
        guard let api = api() else { return }
        generation &+= 1
        let gen = generation
        isSearching = true
        let before = appending ? cursor : nil
        let source = !appending && server && remoteAvailable ? "both" : "local"
        searchTask = Task { [weak self, owner, chat, matched, tag] in
            do {
                let page = try await api.messageSearch(
                    owner.rawValue, chat: chat, query: matched, limit: ChatSearchModel.pageSize, tag: tag,
                    source: source, before: before
                )
                guard let self, gen == generation else { return }
                landed(page, appending: appending)
            } catch {
                guard let self, gen == generation else { return }
                failed(appending: appending)
            }
        }
    }

    private func landed(_ page: SearchPage, appending: Bool) {
        hits = appending ? hits + page.messages : page.messages
        cursor = page.last
        isSearching = false
        hasFailed = false
        isComplete = page.complete || page.last == 0
        if pending, hits.count > index + 1 {
            pending = false
            land(index + 1)
        }
    }

    private func failed(appending: Bool) {
        pending = false
        isSearching = false
        hasFailed = true
        isComplete = true
        if !appending { hits = [] }
    }

    private func land(_ newIndex: Int) {
        guard hits.indices.contains(newIndex) else { return }
        index = newIndex
        let hit = hits[newIndex]
        let ranges = (hit.content?.matches ?? []).map { $0.offset..<($0.offset + $0.length) }
        marked = ranges.isEmpty ? nil : ChatSearchMark(timestamp: hit.timestamp, ranges: ranges)
        show(hit.timestamp)
    }

    private func cancel() {
        generation &+= 1
        searchTask?.cancel()
        if isSearching, let api = api() {
            let owner = owner.rawValue
            let tag = tag
            Task { await api.messageCancel(owner, tag: tag) }
        }
        isSearching = false
    }

    private func drop() {
        typingTask?.cancel()
        typingTask = nil
        pending = false
        cancel()
    }

    private func reset() {
        hits = []
        index = -1
        marked = nil
        hasSearched = false
        isComplete = false
        hasFailed = false
    }
}

/// One message's matched words, in code points of what its bubble shows.
struct ChatSearchMark: Equatable, Sendable {
    let timestamp: Int64
    let ranges: [Range<Int>]
}

extension ChatSearchModel {
    /// The panel's words: which hit of how many, a "+" while pages are left;
    /// nil while there is nothing to say.
    var position: String? {
        if hasFailed {
            return String(localized: "Chat.search.failed", defaultValue: "Search failed")
        }
        guard hasSearched, !(isSearching && index < 0) else { return nil }
        guard !hits.isEmpty else {
            return String(localized: "Chat.search.none", defaultValue: "No results")
        }
        let total = isComplete ? "\(hits.count)" : "\(hits.count)+"
        return String(localized: "Chat.search.position", defaultValue: "\(max(index, 0) + 1) of \(total)")
    }
}
