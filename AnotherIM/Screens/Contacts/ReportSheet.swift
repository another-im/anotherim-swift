import SwiftfulRouting
import SwiftUI

/// "Report…" (anotherim-js views/quiet-actions.ts `reportSpammer`, and
/// Telegram's Report with its reasons): a person is reported to the
/// account's server as spam or abuse, with a comment if the user writes one
/// and the server ids of the messages it is about, and blocked in the same
/// request (libtacky `blocking report`, XEP-0377). The block comes back as
/// `blocking Changed`, so the chat, the contact page and every
/// `BlockingStore` read it blocked from there.
///
/// Offered from the contact page, the chat's menu, a message's menu, the
/// stranger's gate and a group member's card; never for ourselves, a room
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
        guard jid != account else { return nil }
        return Self(account: account, jid: jid, name: name, messageIDs: recentIDs(messages))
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

    var id: String {
        switch self {
        case .report(let target): "report \(target.id)"
        case .hiddenAddress(let name): "hidden \(name)"
        }
    }

    /// Whether a message's menu offers Report…: someone else's message,
    /// not a notice, in a chat with someone (not the self chat) or a group,
    /// where it needs the author's nick.
    static func offers(_ message: TackyMessage, isRoom: Bool, isSelfChat: Bool) -> Bool {
        guard !isSelfChat, !message.isOutgoing, !message.isNotice else { return false }
        return !isRoom || !message.nick.isEmpty
    }

    /// Whether the stranger's gate offers Report…: they are not a contact
    /// and have written to us, the case Telegram's "Report spam" bar is for.
    static func offersAtGate(_ gate: ChatPresenceGateState, messages: [TackyMessage]) -> Bool {
        guard gate == .ask || gate == .bounced else { return false }
        return messages.contains { !$0.isOutgoing && !$0.isNotice }
    }

    /// One message's author. In a 1:1 chat it is the person the chat is
    /// with, and the message's server id goes with the report. In a group
    /// it is the occupant's real JID when the room shows it, with no ids:
    /// a room message's id is the room archive's, and libtacky names the
    /// reported JID as the archive (`by`), so the server would look for it
    /// in the wrong place. Nil for our own message and a notice.
    static func message(
        _ message: TackyMessage,
        chat: BareJID,
        chatName: String,
        account: BareJID,
        isRoom: Bool,
        realJID: BareJID?
    ) -> Self? {
        guard !message.isOutgoing, !message.isNotice else { return nil }
        if isRoom {
            let name = message.nick
            guard !name.isEmpty else { return nil }
            guard let realJID else { return .hiddenAddress(name: name) }
            return ReportTarget.person(realJID, name: name, account: account).map(Self.report)
        }
        guard chat != account else { return nil }
        let ids = message.serverID.isEmpty ? [] : [message.serverID]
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

    private let api: TackyAPI?

    init(target: ReportTarget, api: TackyAPI?) {
        self.target = target
        self.api = api
    }

    /// The comment as sent: trimmed, and none when nothing is left.
    var text: String? {
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var canSend: Bool {
        !busy && api != nil
    }

    /// Report and block; the answer, or nil with `error` said.
    func send() async -> ReportOutcome? {
        guard canSend, let api else { return nil }
        busy = true
        error = nil
        defer { busy = false }
        do {
            return try await api.report(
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
        case .spam: String(localized: "Report.reason.spam.detail", defaultValue: "Unwanted ads, scams or mass messages.")
        case .abuse: String(localized: "Report.reason.abuse.detail", defaultValue: "Harassment, threats or offensive content.")
        }
    }
}

extension ReportOutcome {
    /// The toast once it went: a server that does not read reports took the block alone.
    var toastTitle: String {
        switch self {
        case .reported: String(localized: "Report.done", defaultValue: "Reported and blocked")
        case .blockedOnly: String(localized: "Report.done.blockedOnly", defaultValue: "Blocked. Your server does not accept reports.")
        }
    }
}

/// The reason as an inline choice, the comment, and what else happens,
/// in a sheet of its own as the system's own forms are.
struct ReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: ReportModel
    let onReported: (ReportOutcome) -> Void

    init(target: ReportTarget, api: TackyAPI?, onReported: @escaping (ReportOutcome) -> Void) {
        _model = StateObject(wrappedValue: ReportModel(target: target, api: api))
        self.onReported = onReported
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(selection: $model.reason) {
                        ForEach(TackyTypes.ReportReason.allCases, id: \.self) { reason in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reason.title)
                                Text(reason.detail)
                                    .font(SharedStyle.Fonts.body3)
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
                    Text(String(localized: "Report.reason.header", defaultValue: "Why are you reporting \(model.target.name)?"))
                }

                Section {
                    TextField(
                        String(localized: "Report.comment.placeholder", defaultValue: "Add details (optional)"),
                        text: $model.comment,
                        axis: .vertical
                    )
                    .lineLimit(3...8)
                } header: {
                    Text(String(localized: "Report.comment", defaultValue: "Comment"))
                } footer: {
                    Text(footer)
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
        .presentationDetents([.large])
        .interactiveDismissDisabled(model.busy)
    }

    /// That they are blocked too, and which messages go with it.
    private var footer: String {
        let name = model.target.name
        let blocked = String(
            localized: "Report.footer.blocked",
            defaultValue: "\(name) will also be blocked: they can't message or call you. Your server's administrators receive the report."
        )
        switch model.target.messageIDs.count {
        case 0:
            return blocked

        case 1:
            return blocked + " " + String(localized: "Report.footer.message", defaultValue: "The message goes with it.")

        default:
            return blocked + " " + String(localized: "Report.footer.messages", defaultValue: "Their latest messages go with it.")
        }
    }

    private func send() async {
        guard let outcome = await model.send() else { return }
        onReported(outcome)
        dismiss()
    }
}

/// Presents a `ReportRequest`: the sheet, then the toast on the screen
/// below it; or, for an address the room hides, why there is nothing to report.
private struct ReportPresenter: ViewModifier {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @Binding var request: ReportRequest?
    let onReported: (ReportOutcome) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: target) { target in
                ReportSheet(target: target, api: try? env.api()) { outcome in
                    router.showStatusToast(.normal(iconName: "hand.raised.fill", title: outcome.toastTitle))
                    onReported(outcome)
                }
            }
            .alert(
                String(localized: "Report.hidden.title", defaultValue: "Can't report \(hiddenName)"),
                isPresented: Binding(get: { isHidden }, set: { if !$0 { request = nil } })
            ) {
                Button(.globalOk, role: .cancel) {}
            } message: {
                Text(String(
                    localized: "Report.hidden.message",
                    defaultValue: "This group does not show you their address, so your server can't be told who they are. Ask the group's moderators, or leave the group."
                ))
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

    private var hiddenName: String {
        if case .hiddenAddress(let name) = request { return name }
        return ""
    }

    private var isHidden: Bool {
        if case .hiddenAddress = request { return true }
        return false
    }
}

extension View {
    /// Report… for this screen: set `request` to ask (`ReportRequest`).
    func reportSheet(_ request: Binding<ReportRequest?>, onReported: @escaping (ReportOutcome) -> Void = { _ in }) -> some View {
        modifier(ReportPresenter(request: request, onReported: onReported))
    }
}
