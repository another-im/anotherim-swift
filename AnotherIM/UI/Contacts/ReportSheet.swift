import SwiftfulRouting
import SwiftUI

/// Report: why (each reason with its line, ticked), a comment, and under them that they are blocked too and which
/// messages go with it, with the address; Cancel and Report, red, in the bar.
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
                KitSection(title: String(localized: "Report.reason.header", defaultValue: "Why are you reporting \(name)?")) {
                    ForEach(TackyTypes.ReportReason.allCases, id: \.self) { reason in
                        Button {
                            model.reason = reason
                        } label: {
                            HStack(spacing: SharedStyle.Space.x12) {
                                KitRow(reason.title, subtitle: reason.detail)
                                Image(systemName: "checkmark")
                                    .font(SharedStyle.Fonts.body.weight(.semibold))
                                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                                    .opacity(model.reason == reason ? 1 : 0)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.reason == reason ? .isSelected : [])
                    }
                }
                Section {
                    TextField(String(localized: "Report.comment.placeholder", defaultValue: "Add details (optional)"), text: $model.comment, axis: .vertical)
                        .font(SharedStyle.Fonts.body)
                        .lineLimit(3...8)
                } header: {
                    KitSectionTitle(text: String(localized: "Report.comment", defaultValue: "Comment"))
                } footer: {
                    // the address the report and the block name, so a nick says nothing the sheet does not show
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                        KitSectionNote(text: footer)
                        Text(verbatim: model.target.jid.rawValue)
                            .font(SharedStyle.Fonts.sectionNote)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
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
                        .fontWeight(.semibold)
                        .tint(SharedStyle.Colors.Status.red)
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
        .tint(SharedStyle.Colors.Elements.active)
        .presentationDetents([.large])
        .interactiveDismissDisabled(model.busy)
    }

    /// what the sheet calls them, isolated
    private var name: String {
        ReportTarget.shownName(model.target.name)
    }

    /// that they are blocked too, and which messages go with it
    private var footer: String {
        let blocked = String(
            localized: "Report.footer.blocked",
            defaultValue: "\(name) will also be blocked: they can't message or call you. Your server's administrators receive the report"
        )
        switch model.target.messageIDs.count {
        case 0: return blocked
        case 1: return blocked + ". " + String(localized: "Report.footer.message", defaultValue: "The message goes with it")
        default: return blocked + ". " + String(localized: "Report.footer.messages", defaultValue: "Their latest messages go with it")
        }
    }

    private func send() async {
        guard let outcome = await model.send() else { return }
        onReported(outcome)
        dismiss()
    }
}

/// Presents a `ReportRequest`: the sheet, then the toast and the screen's `onReported` once the sheet is down; or,
/// for an address the room hides or a member gone, why there is nothing to report.
private struct ReportPresenter: ViewModifier {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @Binding var request: ReportRequest?
    let showsToast: Bool
    let onReported: (ReportOutcome) -> Void
    /// what the sheet did, for `onDismiss`
    @State private var outcome: ReportOutcome?

    func body(content: Content) -> some View {
        content
            .sheet(item: target, onDismiss: reported) { target in
                ReportSheet(target: target, api: try? env.api()) { outcome = $0 }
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

    private func reported() {
        guard let outcome else { return }
        self.outcome = nil
        if showsToast {
            router.showStatusToast(.normal(iconName: "hand.raised.fill", title: outcome.toastTitle))
        }
        onReported(outcome)
    }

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
    /// Report… for this screen: set `request` to ask. The toast is this screen's unless `showsToast` is false, for a
    /// screen that leaves on the report and shows it where it lands.
    func reportSheet(_ request: Binding<ReportRequest?>, showsToast: Bool = true, onReported: @escaping (ReportOutcome) -> Void = { _ in }) -> some View {
        modifier(ReportPresenter(request: request, showsToast: showsToast, onReported: onReported))
    }
}
