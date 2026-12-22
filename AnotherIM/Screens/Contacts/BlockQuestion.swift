import SwiftfulRouting
import SwiftUI

/// Block…'s question, one everywhere, and a stranger's Decline's (anotherim-js views/quiet-actions.ts `confirmBlock`,
/// `confirmDecline`). Where the server takes spam reports (XEP-0377) it has a tick, off, that reports them too.
struct BlockQuestion: Identifiable {
    enum Kind {
        case contact
        /// a room's private chat: no server refuses it, the app hides them (`PrivateChatBlock`)
        case privateChat
        case decline
    }

    let kind: Kind
    /// as the question calls them
    let name: String
    /// whom the tick reports, with what they last sent; nil where there is no tick
    var report: ReportTarget?
    /// blocks, or declines
    let onConfirm: @MainActor () async -> Void

    var id: String { "\(kind) \(name)" }

    var title: String {
        let name = ReportTarget.shownName(name)
        return kind == .decline
            ? String(localized: "Block.decline.title", defaultValue: "Decline \(name)?")
            : String(localized: "Block.title", defaultValue: "Block \(name)?")
    }

    var text: String {
        switch kind {
        case .contact:
            String(localized: "Block.message", defaultValue: "They can't message or call you and are not told. You can unblock them any time.")

        case .privateChat:
            String(localized: "Block.message.privateChat", defaultValue: "Their messages are hidden from you and they are not told. You can unblock them any time.")

        case .decline:
            String(localized: "Block.decline.report", defaultValue: "They are blocked too.")
        }
    }

    @MainActor var confirmTitle: String {
        kind == .decline ? ChatContactRequest.declineTitle : Self.confirm
    }

    static var action: String { String(localized: "Block.action", defaultValue: "Block…") }
    static var confirm: String { String(localized: "Block.confirm", defaultValue: "Block") }
    static var unblock: String { String(localized: .settingsAccountBlockingUnblock) }
}

extension AppEnvironment {
    /// Whom a question's tick reports: nil for ourselves, a domain, or where the server takes no spam reports.
    /// `messages` is their open chat's window.
    func reportTarget(_ jid: BareJID, name: String, account: BareJID, messages: [TackyMessage] = []) async -> ReportTarget? {
        guard let target = ReportTarget.person(jid, name: name, account: account, messages: messages),
              await (try? api())?.canReport(account.rawValue) == true
        else { return nil }
        return target
    }
}

/// The question with its tick.
struct BlockQuestionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let question: BlockQuestion
    let onConfirm: (_ reports: Bool) -> Void
    @State private var reports = false

    var body: some View {
        KitFormSheet(
            title: question.title,
            confirmTitle: question.confirmTitle,
            isDestructive: question.kind != .decline,
            onCancel: { dismiss() },
            onConfirm: {
                onConfirm(reports)
                dismiss()
            },
            content: {
                Section {
                    Button {
                        reports.toggle()
                    } label: {
                        HStack(spacing: SharedStyle.Space.x12) {
                            Text(String(localized: "Block.report", defaultValue: "Report this XMPP address for spamming"))
                                .font(SharedStyle.Fonts.body)
                                .foregroundStyle(SharedStyle.Colors.Text.main)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            KitPickMark(isPicked: reports)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(reports ? [.isToggle, .isSelected] : .isToggle)
                } footer: {
                    KitSectionNote(text: question.text)
                }
            }
        )
        .presentationDetents([.medium])
        .presentationSizing(.form)
    }
}

/// Asks a `BlockQuestion`: a sheet where there is a tick, else the system's alert. Ticked, they are reported, which
/// blocks them, and a toast says how it went; a request is declined after it all the same.
private struct BlockQuestionPresenter: ViewModifier {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @Binding var question: BlockQuestion?

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { question?.report == nil ? nil : question }, set: { if $0 == nil { question = nil } })) { asked in
                BlockQuestionSheet(question: asked) { answer(asked, reports: $0) }
            }
            .alert(
                question?.title ?? "",
                isPresented: Binding(get: { question.map { $0.report == nil } ?? false }, set: { if !$0 { question = nil } }),
                presenting: question
            ) { asked in
                Button(.globalCancel, role: .cancel) {}
                Button(asked.confirmTitle, role: .destructive) { answer(asked, reports: false) }
            } message: { asked in
                Text(asked.text)
            }
    }

    private func answer(_ asked: BlockQuestion, reports: Bool) {
        Task {
            if reports, let target = asked.report {
                await report(target)
                guard asked.kind == .decline else { return }
            }
            await asked.onConfirm()
        }
    }

    private func report(_ target: ReportTarget) async {
        do {
            let outcome = try await env.api().report(target.account.rawValue, jid: target.jid.rawValue, reason: .spam, ids: target.messageIDs)
            router.showStatusToast(.normal(iconName: "hand.raised.fill", title: outcome.toastTitle))
        } catch {
            let reason = XMPPError.from(error).message
            router.showStatusToast(.warning(title: String(localized: "Report.failed.reason", defaultValue: "Could not send the report: \(reason)")))
        }
    }
}

extension View {
    /// Block…'s question for this screen: set `question` to ask.
    func blockQuestion(_ question: Binding<BlockQuestion?>) -> some View {
        modifier(BlockQuestionPresenter(question: question))
    }
}
