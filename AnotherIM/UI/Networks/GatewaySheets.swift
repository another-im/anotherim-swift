import SwiftUI

/// Linking an account to a gateway, a stage at a time: the gateway's form filled and sent with Next until it
/// says linked. A stage only waited on (a QR code to scan) has no Next and is asked again by itself.
struct GatewayLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: GatewayLinkModel

    init(entry: GatewayEntry, api: TackyAPI?) {
        _model = StateObject(wrappedValue: GatewayLinkModel(entry: entry, api: api))
    }

    init(model: GatewayLinkModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        let name = model.entry.title
        KitForm {
            Section { GatewayHeader(entry: model.entry) }
            content
        }
        .tint(SharedStyle.Colors.Elements.active)
        .kitSheetBar(String(localized: "Networks.link.title", defaultValue: "Link \(name)"), close: { dismiss() }, trailing: {
            if model.phase == .sending {
                ProgressView()
            } else if model.form != nil, !model.isWaitingStage {
                KitBarTextButton(
                    title: String(localized: "Networks.link.next", defaultValue: "Next"),
                    isProminent: true,
                    isEnabled: model.canSend,
                    action: model.send
                )
            }
        })
        .task { model.start() }
        .onDisappear { model.close() }
        .onChange(of: model.phase) { _, phase in
            if phase == .linked { dismiss() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .asking:
            Section { GatewayWaiting(text: String(localized: "Networks.link.asking", defaultValue: "Asking the network…")) }

        case .form, .sending:
            if let form = model.form {
                Section {
                    if !model.instructions.isEmpty {
                        Text(model.instructions)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                    }
                    if !model.error.isEmpty {
                        KitFormError(text: model.error)
                    }
                    DataFormFieldsView(fields: form.fields, values: $model.answers, images: form.images(model.media))
                    if model.isWaitingStage {
                        GatewayWaiting(text: String(localized: "Networks.link.waiting", defaultValue: "Waiting for the network…"))
                    }
                }
                .disabled(model.phase == .sending)
            }

        case .failed:
            Section {
                if !model.instructions.isEmpty {
                    Text(model.instructions)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                }
                KitFormError(text: model.error)
                    .textSelection(.enabled)
                Button(String(localized: "Networks.link.again", defaultValue: "Try again"), action: model.start)
            }

        case .linked:
            EmptyView()
        }
    }
}

/// a spinner beside the words of what is waited for
struct GatewayWaiting: View {
    let text: String

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ProgressView()
            Text(text)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One of a gateway's commands run a stage at a time: its notes, its form, and the moves the stage offers.
struct GatewayCommandSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: GatewayCommandModel

    init(command: TackyAPI.AdhocCommand, account: BareJID, api: TackyAPI?) {
        _model = StateObject(wrappedValue: GatewayCommandModel(command: command, account: account, api: api))
    }

    init(model: GatewayCommandModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        KitForm {
            if let stage = model.stage {
                stageSections(stage)
            } else if model.error.isEmpty {
                Section {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
            if !model.error.isEmpty {
                Section {
                    KitFormError(text: model.error)
                        .textSelection(.enabled)
                }
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .kitSheetBar(model.command.name.isEmpty ? model.command.node : model.command.name, close: { dismiss() })
        .task { model.start() }
        .onDisappear { model.close() }
    }

    @ViewBuilder
    private func stageSections(_ stage: AdhocStage) -> some View {
        if !stage.notes.isEmpty || stage.form != nil {
            Section {
                ForEach(Array(stage.notes.enumerated()), id: \.offset) { _, note in
                    Text(note.text)
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(note.type == "error" ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.main)
                        .textSelection(.enabled)
                }
                if let form = stage.form {
                    if !form.instructions.isEmpty {
                        Text(form.instructions)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                    }
                    DataFormFieldsView(fields: form.fields, values: $model.answers, images: form.images(stage.media))
                        .disabled(stage.isDone || form.type == "result")
                }
            }
            .disabled(model.busy)
        }
        if !stage.isDone {
            Section {
                ForEach(moves(stage), id: \.self) { action in
                    Button {
                        model.run(action: action)
                    } label: {
                        HStack {
                            Text(title(action))
                                .fontWeight(action == stage.defaultAction ? .semibold : .regular)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if model.busy, action == stage.defaultAction {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(model.busy || (action != "prev" && stage.form.map { !$0.isComplete(model.answers) } ?? false))
                }
            }
        }
    }

    /// the stage's moves, its default first; cancel is the sheet's cross
    private func moves(_ stage: AdhocStage) -> [String] {
        let rest = stage.actions.filter { $0 != "cancel" && $0 != stage.defaultAction }
        return (stage.defaultAction.isEmpty ? [] : [stage.defaultAction]) + rest
    }

    private func title(_ action: String) -> String {
        switch action {
        case "prev": String(localized: "Networks.command.back", defaultValue: "Back")
        case "complete": String(localized: "Networks.command.complete", defaultValue: "Finish")
        case "execute": String(localized: "Networks.command.run", defaultValue: "Run")
        default: String(localized: "Networks.link.next", defaultValue: "Next")
        }
    }
}
