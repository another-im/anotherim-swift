import SwiftUI
import UIKit
import XCTest
@testable import AnotherIM

// The chat list hosted in a window of its own, with the real rows
// (`ChatMessageRow` and the others), driven the way `ChatScreen`
// drives it: the rows as `items`, the insets, a scroll command with its
// token. What the width, anchoring and performance suites share.

/// Rows for the list: a `TackyMessage` per line, oldest first, with
/// varied bodies so the heights differ as a real chat's do.
enum ScrollEngineFixtures {
    static let base: Int64 = 1_780_000_000_000_000
    static let minute: Int64 = 60_000_000

    private static let bodies = [
        "ok", "See you at 7 then?", "Sure, I will bring the documents and the keys.",
        "This is a rather long message that certainly wraps over several lines on a phone, to see how the bubble grows when there is more to say than fits in one line.",
        "👍", "Call me when you land", "Where did you put the charger? I looked in the kitchen drawer and in the bag.",
        "Thanks!", "Running ten minutes late, sorry", "The meeting moved to Thursday; same room, same time, and the agenda is unchanged apart from the budget item which moves to the end."
    ]

    /// `count` rows ending at `base + count` minutes, alternating author in
    /// short runs; every seventh row carries a reaction.
    static func messages(count: Int, from first: Int = 0) -> [TackyMessage] {
        (first ..< first + count).map { message(index: $0) }
    }

    /// `count` rows of pictures, videos and files of declared sizes, some with a caption, none fetched.
    static func messagesWithFiles(count: Int) -> [TackyMessage] {
        (0 ..< count).map { index in
            let outgoing = (index / 2) % 2 == 0
            let attachment: JSONValue = switch index % 3 {
            case 0: ["url": .string("https://example.org/p\(index).jpg"), "type": "image", "mime": "image/jpeg", "name": "p.jpg", "size": 120_000, "thumb_width": 1200, "thumb_height": 900]
            case 1: ["url": .string("https://example.org/v\(index).mp4"), "type": "video", "mime": "video/mp4", "name": "v.mp4", "size": 4_000_000, "thumb_width": 720, "thumb_height": 1280, "duration": 42000]
            default: ["url": .string("https://example.org/d\(index).pdf"), "type": "file", "mime": "application/pdf", "name": "Quarterly report.pdf", "size": 812_000]
            }
            let body = index % 4 == 0 ? bodies[index % bodies.count] : ""
            return TackyMessage(.object([
                "timestamp": .number(Double(base + Int64(index) * minute)), "is_outgoing": .bool(outgoing), "jid": "ann@example.org",
                "from_jid": outgoing ? "me@example.org" : "ann@example.org", "nick": "", "server_status": "sent",
                "content": ["type": "media", "body": .string(body), "attachments": [attachment]]
            ]))
        }
    }

    static func message(index: Int, status: String = "sent", reactions: [String: Int] = [:]) -> TackyMessage {
        // Rows before `base` have negative indices: the same cycle, counted backwards.
        let cycle = ((index % bodies.count) + bodies.count) % bodies.count
        let outgoing = ((index / 3) % 2 + 2) % 2 == 0
        var fields: [String: JSONValue] = [
            "timestamp": .number(Double(base + Int64(index) * minute)), "is_outgoing": .bool(outgoing), "jid": "ann@example.org",
            "from_jid": outgoing ? "me@example.org" : "ann@example.org", "nick": "",
            "server_status": .string(status), "content": ["type": "text", "body": .string(bodies[cycle])]
        ]
        var allReactions = reactions
        if index % 7 == 0, allReactions.isEmpty { allReactions["❤️"] = 1 }
        if !allReactions.isEmpty {
            fields["reactions"] = .object(allReactions.mapValues { count in
                .object(["reactors": .array((0 ..< count).map { .string("r\($0)@example.org") }), "mine": .bool(false)])
            })
        }
        return TackyMessage(.object(fields))
    }
}

/// What the list hears from the screen and tells it back.
@MainActor
final class ScrollEngineHostModel: ObservableObject {
    @Published var items: [ChatScreenItem] = []
    @Published var insets = UIEdgeInsets(top: 60, left: 0, bottom: 56, right: 0)
    @Published var isLoadingOlder = false
    @Published var command: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @Published var token: UInt64 = 0
    @Published var measureToken: UInt64 = 0
    var reachedTop = 0
    var readerPlace: ScrollEngineReaderPlace<ChatScreenItem.ID>?
    var leftPlace: ScrollEngineReaderPlace<ChatScreenItem.ID>?
    var atBottom = true
    var atBottomChanges: [Bool] = []

    func scroll(_ command: ScrollEngineScrollCommand<ChatScreenItem.ID>) {
        self.command = command
        token &+= 1
    }
}

private struct ScrollEngineHostView: View {
    @ObservedObject var model: ScrollEngineHostModel
    let env: AppEnvironment
    let owner: BareJID
    let peer: BareJID

    var body: some View {
        ScrollEngineListView(
            items: model.items,
            cellContent: row,
            isLoadingOlder: model.isLoadingOlder,
            contentInsets: model.insets,
            scrollCommand: model.command,
            scrollCommandToken: model.token,
            measureToken: model.measureToken,
            onReachedTop: { model.reachedTop += 1 },
            onIsAtBottomChanged: { atBottom in
                model.atBottom = atBottom
                model.atBottomChanges.append(atBottom)
            },
            readerPlace: model.readerPlace,
            onReaderPlaceChanged: { model.leftPlace = $0 }
        )
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func row(_ item: ChatScreenItem) -> some View {
        switch item {
        case .message(let container):
            ChatMessageRow(
                container: container,
                context: ChatRowContext(
                    avatars: env.avatars,
                    owner: owner,
                    chat: peer,
                    canReply: { _ in true },
                    canReact: { _ in true }
                )
            )

        case .daySeparator(let separator):
            ChatDayRow(title: separator.title)

        case .newMessages:
            ChatNewMessagesRow()

        case .notice(let notice):
            ChatNoticeRow(text: notice.text)

        case .unreadableRun(let run):
            ChatUnreadableRunRow(run: run)
        }
    }
}

/// The list in a window: `pump` runs the main loop so SwiftUI hands the
/// model's changes to the engine and UIKit lays them out.
@MainActor
final class ScrollEngineHost {
    let model = ScrollEngineHostModel()
    let window: UIWindow
    private let env = AppEnvironment.makeForTesting(transport: FakeTransport())

    init(width: CGFloat = 390, height: CGFloat = 844) {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
        let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
        window.rootViewController = UIHostingController(rootView: ScrollEngineHostView(model: model, env: env, owner: owner, peer: peer))
        window.makeKeyAndVisible()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Run the main loop for `seconds`.
    func pump(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// Run the main loop until `done` holds, at most `timeout` seconds:
    /// what the list tells the screen comes a main-queue turn after the
    /// layout (the engine does not change SwiftUI state inside an
    /// update), and a loaded machine may take longer than a fixed pump.
    func pump(until done: () -> Bool, timeout: TimeInterval = 3) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !done(), Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
    }

    /// One turn of the main loop: SwiftUI commits what changed, UIKit lays it out.
    func turn() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
    }

    var collectionView: UICollectionView {
        guard let view = Self.descendants(of: window).compactMap({ $0 as? UICollectionView }).first else {
            preconditionFailure("the list's collection view is not in the window")
        }
        return view
    }

    /// The rows on screen, top to bottom, with their frames in content space.
    func visibleRows() -> [(id: ChatScreenItem.ID, frame: CGRect)] {
        let collectionView = collectionView
        return collectionView.indexPathsForVisibleItems.sorted().compactMap { indexPath in
            guard indexPath.item < model.items.count, let attributes = collectionView.layoutAttributesForItem(at: indexPath) else { return nil }
            return (model.items[indexPath.item].id, attributes.frame)
        }
    }

    /// Where `id`'s row sits on screen (its top, relative to the list's top edge).
    func screenY(of id: ChatScreenItem.ID) -> CGFloat? {
        guard let index = model.items.firstIndex(where: { $0.id == id }),
              let attributes = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))
        else { return nil }
        return attributes.frame.minY - collectionView.contentOffset.y
    }

    /// The list's geometry, for a failure's message.
    var geometry: String {
        let view = collectionView
        return "offset \(view.contentOffset.y) content \(view.contentSize.height) bounds \(view.bounds.size) insets \(view.adjustedContentInset)"
    }

    var isAtBottom: Bool {
        let view = collectionView
        let visibleBottom = view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom
        return view.contentSize.height - visibleBottom <= 20
    }

    var isAtTop: Bool {
        let view = collectionView
        return view.contentOffset.y <= -view.adjustedContentInset.top + 1
    }

    func scrollToTop() {
        let view = collectionView
        view.contentOffset = CGPoint(x: 0, y: -view.adjustedContentInset.top)
    }

    static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}

/// The main thread's CPU time so far, user and system: what a scenario
/// costs the thread that draws, whatever the loop waited for in between.
func mainThreadCPUTime() -> TimeInterval {
    var info = thread_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
    let thread = mach_thread_self()
    defer { mach_port_deallocate(mach_task_self_, thread) }
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return TimeInterval(info.user_time.seconds) + TimeInterval(info.user_time.microseconds) / 1_000_000
        + TimeInterval(info.system_time.seconds) + TimeInterval(info.system_time.microseconds) / 1_000_000
}
