import Foundation

/// One stage of an ad-hoc command (XEP-0050), as `adhoc execute` answers it.
struct AdhocStage: Equatable {
    let status: String
    let sessionID: String
    let actions: [String]
    let defaultAction: String
    let form: DataForm?
    let media: [String: Data]
    let notes: [(type: String, text: String)]

    init(_ value: JSONValue) {
        status = value["status"].stringValue
        sessionID = value["sessionid"].stringValue
        actions = value["actions"].stringArray
        defaultAction = value["default"].stringValue
        let form = value["form"]
        self.form = form.objectValue.isEmpty ? nil : DataForm(form)
        media = value["media"].objectValue.compactMapValues { Data(base64Encoded: $0["data"].stringValue) }
        notes = value["notes"].arrayValue.map { ($0["type"].stringValue, $0["text"].stringValue) }
    }

    var isDone: Bool { status != "executing" }

    static func == (lhs: AdhocStage, rhs: AdhocStage) -> Bool {
        lhs.status == rhs.status && lhs.sessionID == rhs.sessionID && lhs.actions == rhs.actions
            && lhs.form == rhs.form && lhs.notes.map(\.text) == rhs.notes.map(\.text)
    }
}

/// Running one of a gateway's commands, a stage at a time: its form, its
/// notes, and the moves the stage offers.
@MainActor
final class GatewayCommandModel: ObservableObject {
    @Published private(set) var stage: AdhocStage?
    @Published private(set) var busy = false
    @Published private(set) var error = ""
    @Published var answers: [String: [String]] = [:]

    let command: TackyAPI.AdhocCommand
    private let account: BareJID
    private let api: TackyAPI?

    init(command: TackyAPI.AdhocCommand, account: BareJID, api: TackyAPI?) {
        self.command = command
        self.account = account
        self.api = api
    }

    func start() {
        run(action: nil)
    }

    func run(action: String?) {
        guard let api, !busy else { return }
        let stage = stage
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let answer = try await api.adhocExecute(
                    account.rawValue, jid: command.jid, node: command.node,
                    sessionID: stage?.sessionID.isEmpty == false ? stage?.sessionID : nil,
                    action: action,
                    form: action == "prev" ? nil : stage?.form?.raw,
                    values: action == "prev" ? nil : stage?.form.map { $0.wireValues(answers) }
                )
                let next = AdhocStage(answer)
                answers = next.form.map(DataFormFieldsView.initialValues) ?? [:]
                self.stage = next
            } catch {
                self.error = XMPPError.from(error).message
            }
        }
    }

    /// The sheet went away: a command still running is cancelled at the service.
    func close() {
        guard let api, let stage, !stage.isDone, !stage.sessionID.isEmpty else { return }
        let command = command
        let account = account
        Task {
            _ = try? await api.adhocExecute(account.rawValue, jid: command.jid, node: command.node, sessionID: stage.sessionID, action: "cancel")
        }
    }
}
