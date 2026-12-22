import SwiftfulRouting
import SwiftUI

/// "Report…" (anotherim-js views/quiet-actions.ts `reportSpammer`, and
/// Telegram's Report with its reasons): a person is reported to the
/// account's server as spam or abuse, with a comment if the user writes one
/// and the server ids of the messages it is about, and blocked in the same
/// request (libtacky `blocking report`, XEP-0377). The block comes back as
/// `blocking Changed`, so the chat, the contact page and every
/// `Blocked contacts` read it blocked from there.
///
/// Offered from a message's menu and a group member's card, whether the server
/// reads reports or not (App Store 1.2); elsewhere it is Block…'s tick
/// (`BlockQuestion`). Never for ourselves, a room
/// or an occupant whose address the room hides, since only a real JID can
/// be blocked and reported.
struct ReportTarget: Identifiable, Equatable {
    let account: BareJID
    let jid: BareJID
    /// What the sheet calls them.
    let name: String
    /// Server ids (XEP-0359) of the messages the report is about.
    let messageIDs: [String]

    var id: String { "\(account.rawValue) \(jid.rawValue)" }

    /// At most this many of a person's messages go with a report, the most
    /// recent (the web's `REPORT_IDS`).
    static let maxMessageIDs = 10

    /// A person, from their chat or their page, with what they last sent
    /// us in the chat open (`messages`, empty from the page).
    static func person(_ jid: BareJID, name: String, account: BareJID, messages: [TackyMessage] = []) -> Self? {
        guard isReportable(jid, account: account) else { return nil }
        return Self(account: account, jid: jid, name: name, messageIDs: recentIDs(messages))
    }

    /// Whether a chat's address is a person's to report: not ourselves, and
    /// not a bare domain (a server's own notices, a gateway, a component),
    /// which XEP-0191 would block with everyone on it (the web's
    /// `isReportable`).
    static func isReportable(_ jid: BareJID, account: BareJID) -> Bool {
        jid != account && jid.localpart != nil
    }

    /// The name as the sheet says it: one line, with no control character
    /// and in a bidi isolate (U+2068…U+2069), so a nick the person chose
    /// cannot turn the sentence around it or forge the rest of it.
    static func shownName(_ name: String) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: name.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: false
            default: true
            }
        })
        return "\u{2068}\(String(view))\u{2069}"
    }

    /// The server ids of their own messages in the window, the latest
    /// `maxMessageIDs`: what they sent, never ours, a call row, a notice or
    /// a message they took back (web `reportIds`).
    static func recentIDs(_ messages: [TackyMessage]) -> [String] {
        let ids = messages.lazy
            .filter { !$0.isOutgoing && !$0.retracted && !$0.serverID.isEmpty && $0.call == nil && !$0.isNotice }
            .map(\.serverID)
        return Array(Array(ids).suffix(maxMessageIDs))
    }
}

/// What a Report… asks for: the sheet, or why there is none.
enum ReportRequest: Identifiable, Equatable {
    case report(ReportTarget)
    /// A group occupant whose address the room does not show us.
    case hiddenAddress(name: String)
    /// A group message whose author has left: the room names no one to report.
    case gone(name: String)

    var id: String {
        switch self {
        case .report(let target): "report \(target.id)"
        case .hiddenAddress(let name): "hidden \(name)"
        case .gone(let name): "gone \(name)"
        }
    }

    /// Whether a message's menu offers Report…: someone else's message,
    /// not a notice, in a group (where it needs the author's nick) or a
    /// chat with a person (`ReportTarget.isReportable`: not ourselves, not
    /// a domain).
    static func offers(_ message: TackyMessage, chat: BareJID, account: BareJID, isRoom: Bool) -> Bool {
        guard !message.isOutgoing, !message.isNotice else { return false }
        return isRoom ? !message.nick.isEmpty : ReportTarget.isReportable(chat, account: account)
    }

    /// Who a room message's author is now (`author(of:)`).
    enum RoomAuthor: Equatable {
        /// In the room, with the real JID it shows, or nil where it hides it.
        case present(BareJID?)
        /// Left since: the room names no one to report.
        case gone
    }

    /// A room message's author as the room shows them now: the occupant
    /// under the message's occupant id (XEP-0421), which a nick change
    /// does not move and no one else can take, so a nick given up and
    /// taken by another is not them; by the nick alone (`byNick`) when the
    /// message came without an id.
    static func author(
        of message: TackyMessage,
        occupants: [String: TackyTypes.Occupant],
        byNick: (String) -> BareJID?
    ) -> RoomAuthor {
        guard !message.occupantID.isEmpty else { return .present(byNick(message.nick)) }
        guard let occupant = occupants.values.first(where: { $0.occupantId == message.occupantID }) else { return .gone }
        guard let full = occupant.jid, !full.isEmpty else { return .present(nil) }
        return .present(try? BareJID(String(full.split(separator: "/", maxSplits: 1).first ?? Substring(full))))
    }

    /// One message's author. In a 1:1 chat it is the person the chat is
    /// with, and the message's server id goes with the report (not a call
    /// row's or a retracted one's, as `recentIDs` leaves them out). In a
    /// group it is the occupant's real JID when the room shows it
    /// (`author`), with no ids: a room message's id is the room archive's,
    /// and libtacky names the reported JID as the archive (`by`), so the
    /// server would look for it in the wrong place. Nil for our own message
    /// and a notice.
    static func message(
        _ message: TackyMessage,
        chat: BareJID,
        chatName: String,
        account: BareJID,
        isRoom: Bool,
        author: RoomAuthor
    ) -> Self? {
        guard !message.isOutgoing, !message.isNotice else { return nil }
        if isRoom {
            let name = message.nick
            guard !name.isEmpty else { return nil }
            switch author {
            case .gone: return .gone(name: name)
            case .present(nil): return .hiddenAddress(name: name)
            case .present(let realJID?): return ReportTarget.person(realJID, name: name, account: account).map(Self.report)
            }
        }
        guard ReportTarget.isReportable(chat, account: account) else { return nil }
        let ids = message.serverID.isEmpty || message.retracted || message.call != nil ? [] : [message.serverID]
        return .report(ReportTarget(account: account, jid: chat, name: chatName, messageIDs: ids))
    }

    /// A member's card: their real JID (an occupant's as the room shows it,
    /// an absent member's from the list), else why it cannot be reported.
    /// Nil for our own card.
    static func member(_ row: RoomPresentation.MemberRow, account: BareJID) -> Self? {
        guard !row.isSelf else { return nil }
        guard let jid = try? BareJID(row.jid) else { return .hiddenAddress(name: row.displayName) }
        return ReportTarget.person(jid, name: row.displayName, account: account).map(Self.report)
    }
}

/// The sheet's state: the reason, the comment, the request out.
@MainActor
final class ReportModel: ObservableObject {
    let target: ReportTarget
    @Published var reason: TackyTypes.ReportReason = .spam
    @Published var comment = ""
    @Published private(set) var busy = false
    @Published var error: String?
    /// Connected; a report offline reaches nobody.
    @Published private(set) var isOnline = false
    /// The server blocks (XEP-0191), which a report stands on; nil until read.
    @Published private(set) var serverBlocks: Bool?
    /// The server reads reports (XEP-0377): only then the sheet says who receives it.
    @Published private(set) var serverReadsReports = false

    private let runtime: XMPPRuntime?

    init(target: ReportTarget, runtime: XMPPRuntime?) {
        self.target = target
        self.runtime = runtime
    }

    /// Reads what the server can now and again as the connection, its features or its block list change.
    func watch() async {
        guard let runtime else { return }
        let account = target.account
        let events = await runtime.events { event in
            guard event.account == account else { return false }
            switch event.kind {
            case .connectionState, .disconnected, .capsServerFeatures, .blockingChanged: return true
            default: return false
            }
        }
        await read(runtime)
        for await _ in events {
            guard !Task.isCancelled else { return }
            await read(runtime)
        }
    }

    private func read(_ runtime: XMPPRuntime) async {
        let acc = target.account.rawValue
        isOnline = await runtime.state(for: target.account).permitsOnlineActions
        serverBlocks = try? await runtime.api.blockingSupported(acc)
        serverReadsReports = serverBlocks == true ? await runtime.api.readsReports(acc) : false
    }

    /// The comment as sent: trimmed, and none when nothing is left.
    var text: String? {
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var canSend: Bool {
        !busy && isOnline && serverBlocks == true
    }

    /// Report and block; the answer, or nil with `error` said.
    func send() async -> ReportOutcome? {
        guard canSend, let runtime else { return nil }
        busy = true
        error = nil
        defer { busy = false }
        do {
            return try await runtime.api.report(
                target.account.rawValue,
                jid: target.jid.rawValue,
                reason: reason,
                ids: target.messageIDs,
                text: text
            )
        } catch {
            self.error = XMPPError.from(error).message
            return nil
        }
    }
}

extension TackyTypes.ReportReason {
    var title: String {
        switch self {
        case .spam: String(localized: "Report.reason.spam", defaultValue: "Spam")
        case .abuse: String(localized: "Report.reason.abuse", defaultValue: "Abuse")
        }
    }

    var detail: String {
        switch self {
        case .spam: String(localized: "Report.reason.spam.detail", defaultValue: "Unwanted ads, scams or mass messages")
        case .abuse: String(localized: "Report.reason.abuse.detail", defaultValue: "Harassment, threats or offensive content")
        }
    }
}

extension ReportOutcome {
    /// The toast once it went: a server that does not read reports took the block alone.
    var toastTitle: String {
        switch self {
        case .reported: String(localized: "Report.done", defaultValue: "Reported and blocked")
        case .blockedOnly: String(localized: "Report.done.blockedOnly", defaultValue: "Blocked. Your server does not accept reports")
        }
    }
}

/// The reason as an inline choice, the comment, and what else happens,
/// in a sheet of its own as the system's own forms are.
struct ReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: ReportModel
    let onReported: (ReportOutcome) -> Void

    init(target: ReportTarget, runtime: XMPPRuntime?, onReported: @escaping (ReportOutcome) -> Void) {
        _model = StateObject(wrappedValue: ReportModel(target: target, runtime: runtime))
        self.onReported = onReported
    }

    var body: some View {
        NavigationStack {
            Form {
                SharedSection {
                    Picker(selection: $model.reason) {
                        ForEach(TackyTypes.ReportReason.allCases, id: \.self) { reason in
                            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                                Text(reason.title)
                                Text(reason.detail)
                                    .font(SharedStyle.Fonts.subheadline)
                                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                            }
                            .tag(reason)
                        }
                    } label: {
                        Text(String(localized: "Report.reason", defaultValue: "Reason"))
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(String(localized: "Report.reason.header", defaultValue: "Why are you reporting \(name)?"))
                }

                SharedSection {
                    TextField(
                        String(localized: "Report.comment.placeholder", defaultValue: "Add details (optional)"),
                        text: $model.comment,
                        axis: .vertical
                    )
                    .lineLimit(3...8)
                } header: {
                    Text(String(localized: "Report.comment", defaultValue: "Comment"))
                } footer: {
                    // The address the report and the block name, so a nick
                    // says nothing the sheet does not show.
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                        if model.isOnline, model.serverBlocks == false {
                            Text(String(localized: .settingsAccountBlockingUnsupported))
                        } else {
                            Text(footer)
                        }
                        Text(verbatim: model.target.jid.rawValue)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(String(localized: "Report.title", defaultValue: "Report"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.globalCancel) { dismiss() }
                        .disabled(model.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.busy {
                        ProgressView()
                    } else {
                        Button(String(localized: "Report.send", defaultValue: "Report"), role: .destructive) {
                            Task { await send() }
                        }
                        .disabled(!model.canSend)
                    }
                }
            }
            .alert(
                String(localized: "Report.failed", defaultValue: "Could not send the report"),
                isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
            ) {
                Button(.globalOk, role: .cancel) {}
            } message: {
                Text(model.error ?? "")
            }
        }
        .task { await model.watch() }
        .presentationDetents([.large])
        .interactiveDismissDisabled(model.busy)
    }

    /// What the sheet calls them, isolated (`ReportTarget.shownName`).
    private var name: String {
        ReportTarget.shownName(model.target.name)
    }

    /// That they are blocked too, and, where the server reads reports, who gets it and which messages go with it.
    private var footer: String {
        let blocked = String(
            localized: "Report.footer.blocked",
            defaultValue: "\(name) will also be blocked: they can't message or call you"
        )
        guard model.serverReadsReports else { return blocked }
        let told = blocked + ". " + String(localized: "Report.footer.admins", defaultValue: "Your server's administrators receive the report")
        switch model.target.messageIDs.count {
        case 0:
            return told

        case 1:
            return told + ". " + String(localized: "Report.footer.message", defaultValue: "The message goes with it")

        default:
            return told + ". " + String(localized: "Report.footer.messages", defaultValue: "Their latest messages go with it")
        }
    }

    private func send() async {
        guard let outcome = await model.send() else { return }
        onReported(outcome)
        dismiss()
    }
}

/// Presents a `ReportRequest`: the sheet, then the toast on the screen
/// below it (`showsToast`) and the screen's own `onReported`, once the sheet
/// is down -- a screen that leaves then (the member's card) does not pull
/// the sheet's presentation from under it; or, for an address the room
/// hides, why there is nothing to report.
private struct ReportPresenter: ViewModifier {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @Binding var request: ReportRequest?
    let showsToast: Bool
    let onReported: (ReportOutcome) -> Void
    /// What the sheet did, for `onDismiss`.
    @State private var outcome: ReportOutcome?

    func body(content: Content) -> some View {
        content
            .sharedSheet(item: target, onDismiss: reported) { target in
                ReportSheet(target: target, runtime: try? env.xmppRuntime()) { outcome = $0 }
            }
            .alert(
                String(localized: "Report.hidden.title", defaultValue: "Can't report \(refusedName)"),
                isPresented: Binding(get: { refusal != nil }, set: { if !$0 { request = nil } })
            ) {
                Button(.globalOk, role: .cancel) {}
            } message: {
                if case .gone = refusal {
                    Text(String(
                        localized: "Report.gone.message",
                        defaultValue: "They have left the group, so your server can't be told who they are. Ask the group's moderators"
                    ))
                } else {
                    Text(String(
                        localized: "Report.hidden.message",
                        defaultValue: "This group does not show you their address, so your server can't be told who they are. Ask the group's moderators, or leave the group"
                    ))
                }
            }
    }

    private var target: Binding<ReportTarget?> {
        Binding(
            get: {
                if case .report(let target) = request { return target }
                return nil
            },
            set: { if $0 == nil { request = nil } }
        )
    }

    /// The sheet is down: nothing when it was cancelled.
    private func reported() {
        guard let outcome else { return }
        self.outcome = nil
        if showsToast {
            router.showStatusToast(.normal(iconName: "hand.raised.fill", title: outcome.toastTitle))
        }
        onReported(outcome)
    }

    /// Why there is nothing to report, when that is the request.
    private var refusal: ReportRequest? {
        switch request {
        case .hiddenAddress, .gone: request
        default: nil
        }
    }

    private var refusedName: String {
        switch request {
        case .hiddenAddress(let name), .gone(let name): ReportTarget.shownName(name)
        default: ""
        }
    }
}

extension View {
    /// Report… for this screen: set `request` to ask (`ReportRequest`). The
    /// toast is this screen's unless `showsToast` is false, for a screen
    /// that leaves on the report and shows it where it lands.
    func reportSheet(
        _ request: Binding<ReportRequest?>,
        showsToast: Bool = true,
        onReported: @escaping (ReportOutcome) -> Void = { _ in }
    ) -> some View {
        modifier(ReportPresenter(request: request, showsToast: showsToast, onReported: onReported))
    }
}
