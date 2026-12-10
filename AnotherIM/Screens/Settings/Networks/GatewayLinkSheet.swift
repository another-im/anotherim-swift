import SwiftUI

/// Linking an account to a gateway the standard way (XEP-0100 4.1, as
/// anotherim-js's state/gateway-register.ts does it): the gateway's
/// XEP-0077 form is filled and sent; a gateway whose linking takes more
/// than one round (the code after the phone number, a QR code to scan)
/// answers with the next form in its refusal (XEP-0077 3.3), filled and
/// sent the same way, until it says registered. libtacky adds the gateway
/// to the roster then.
@MainActor
final class GatewayLinkModel: ObservableObject {
    enum Phase: Equatable {
        case asking
        case form
        case sending
        case linked
        case failed
    }

    /// The pause before a stage only waited on (a QR code) is sent again.
    static let waitRound: Duration = .milliseconds(1500)

    /// The FORM_TYPEs of a gateway's login stages (tackygram's docs/linking.md);
    /// the retired urn:tacky and urn:tackygram names are not taken.
    private static let loginForms: Set<String> = [
        "jabber:iq:register", "https://ns.another.im/gateway-login/1"
    ]

    @Published private(set) var phase: Phase = .asking
    @Published private(set) var form: DataForm?
    @Published private(set) var media: [String: Data] = [:]
    @Published private(set) var instructions = ""
    @Published private(set) var error = ""
    @Published var answers: [String: [String]] = [:]

    let entry: GatewayEntry
    private let api: TackyAPI?
    private var round = 0
    private var waiter: Task<Void, Never>?

    init(entry: GatewayEntry, api: TackyAPI?) {
        self.entry = entry
        self.api = api
    }

    var canSend: Bool {
        guard phase == .form, let form else { return false }
        return form.isComplete(answers)
    }

    /// The form is a stage the user only waits on: tackygram's `qr` and `wait` steps.
    var isWaitingStage: Bool { ["qr", "wait"].contains(step) }

    private var step: String {
        guard let form, Self.loginForms.contains(Self.value("FORM_TYPE", in: form)) else { return "" }
        return Self.value("step", in: form)
    }

    /// A login is under way at the gateway: a later stage is up, or the method went and has no answer yet.
    private var loginUnderWay: Bool {
        guard phase == .form || phase == .sending, form != nil else { return false }
        return !step.isEmpty && (step != "method" || phase == .sending)
    }

    func start() {
        guard let api else {
            fail(XMPPError.offline.message)
            return
        }
        GatewayList.shared.beginLinking(entry)
        round += 1
        let current = round
        phase = .asking
        Task {
            do {
                let answer = try await api.gatewayRegistration(entry.account.rawValue, jid: entry.jid)
                guard current == round else { return }
                if answer.registered {
                    linked()
                } else {
                    take(answer, error: "")
                }
            } catch {
                guard current == round else { return }
                fail(XMPPError.from(error).message)
            }
        }
    }

    func send() {
        guard let api, let form, phase == .form else { return }
        waiter?.cancel()
        round += 1
        let current = round
        phase = .sending
        error = ""
        let values = form.wireValues(answers)
        Task {
            do {
                let answer = try await api.gatewayRegister(entry.account.rawValue, jid: entry.jid, form: form, values: values)
                guard current == round else { return }
                if answer.registered {
                    linked()
                } else {
                    take(answer, error: answer.error)
                }
            } catch {
                guard current == round else { return }
                fail(XMPPError.from(error).message)
            }
        }
    }

    /// The sheet went away: a login left half way is dropped at the gateway
    /// by a fresh get, whose answer goes nowhere, so the next Link starts over.
    func close() {
        let abandoned = loginUnderWay
        round += 1
        waiter?.cancel()
        GatewayList.shared.endLinking(entry)
        guard let api else { return }
        let entry = entry
        Task {
            if abandoned {
                _ = try? await api.gatewayRegistration(entry.account.rawValue, jid: entry.jid)
            } else {
                await GatewayList.shared.readRegistration(entry, api: api)
            }
        }
    }

    private func take(_ answer: GatewayRegistration, error said: String) {
        let instructions = answer.instructions.isEmpty ? (answer.form?.instructions ?? "") : answer.instructions
        guard let form = answer.form, !form.fields.isEmpty else {
            self.form = nil
            self.instructions = instructions
            if !answer.url.isEmpty {
                fail(String(localized: "Networks.link.web", defaultValue: "This network links on the web: \(answer.url)"))
            } else {
                fail(said.isEmpty ? String(localized: "Networks.link.nothing", defaultValue: "The network asks nothing to link") : said)
            }
            return
        }
        self.form = form
        media = answer.media
        self.instructions = instructions
        answers = DataFormFieldsView.initialValues(form)
        // on a stage only waited on the error's text is the gateway's "scan the code", never a refusal
        error = said != instructions && !isWaitingStage ? said : ""
        phase = .form
        if isWaitingStage {
            let current = round
            waiter = Task { [weak self] in
                try? await Task.sleep(for: Self.waitRound)
                guard !Task.isCancelled, let self, current == self.round else { return }
                self.send()
            }
        }
    }

    private func linked() {
        form = nil
        phase = .linked
        GatewayList.shared.setRegistered(true, for: entry)
    }

    private func fail(_ message: String) {
        error = message
        phase = .failed
    }

    private static func value(_ variable: String, in form: DataForm) -> String {
        form.fields.first { $0.variable == variable }?.values.first ?? ""
    }
}

struct GatewayLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: GatewayLinkModel

    init(entry: GatewayEntry, api: TackyAPI?) {
        _model = StateObject(wrappedValue: GatewayLinkModel(entry: entry, api: api))
    }

    var body: some View {
        Form {
            SharedSection {
                GatewayHeader(entry: model.entry)
            }
            .listRowBackground(Color.clear)

            content
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: "Networks.link.title", defaultValue: "Link \(model.entry.title)"),
            leading: {
                SharedTopBarButton(image: Image(systemName: "xmark")) {
                    dismiss()
                }
            }
        )
        .sharedTopBarOverWindow()
        .task {
            model.start()
        }
        .onDisappear {
            model.close()
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .linked {
                dismiss()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .asking:
            SharedSection {
                HStack(spacing: SharedStyle.Space.x12) {
                    ProgressView()
                    Text(String(localized: "Networks.link.asking", defaultValue: "Asking the network…"))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }

        case .form, .sending:
            if let form = model.form {
                SharedSection(
                    header: EmptyView(),
                    footer: Group {
                        if model.isWaitingStage {
                            HStack(spacing: SharedStyle.Space.x8) {
                                ProgressView()
                                Text(String(localized: "Networks.link.waiting", defaultValue: "Waiting for the network…"))
                            }
                        }
                    }
                ) {
                    if !model.instructions.isEmpty {
                        Text(model.instructions)
                            .font(SharedStyle.Fonts.subheadline)
                    }
                    if !model.error.isEmpty {
                        Text(model.error)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                    DataFormFieldsView(fields: form.fields, values: $model.answers, images: form.images(model.media))
                }
                .disabled(model.phase == .sending)

                if !model.isWaitingStage {
                    SharedSection {
                        Button {
                            model.send()
                        } label: {
                            HStack {
                                Text(String(localized: "Networks.link.next", defaultValue: "Next"))
                                if model.phase == .sending {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(!model.canSend)
                    }
                }
            }

        case .failed:
            SharedSection {
                if !model.instructions.isEmpty {
                    Text(model.instructions)
                        .font(SharedStyle.Fonts.subheadline)
                }
                Text(model.error)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
                    .textSelection(.enabled)
                Button(String(localized: "Networks.link.again", defaultValue: "Try again")) {
                    model.start()
                }
            }

        case .linked:
            EmptyView()
        }
    }
}

/// A gateway's mark, name and address, on top of its pages.
struct GatewayHeader: View {
    let entry: GatewayEntry

    var body: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            GatewayMark(network: entry.network, side: 64)
            Text(entry.title)
                .font(SharedStyle.Fonts.title3.weight(.semibold))
            Text(entry.jid)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }
}

/// The network's mark on a disc of its colour, as on a picture's badge.
struct GatewayMark: View {
    let network: ChatNetwork
    let side: CGFloat

    var body: some View {
        Image(systemName: network.symbol)
            .font(.system(size: side * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(network.color, in: Circle())
            .accessibilityHidden(true)
    }
}
